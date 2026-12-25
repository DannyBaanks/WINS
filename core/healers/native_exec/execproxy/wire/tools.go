package wire

import (
	"encoding/base64"
	"regexp"
	"sort"
	"strings"
	"unicode/utf16"
)

// OutputMode says how the daemon must rewrite a tool's stdout so that the
// Windows caller sees Windows paths where the native tool prints native ones.
type OutputMode int

const (
	OutRaw OutputMode = iota
	OutPathLines        // every line that is an absolute native path (git rev-parse)
	OutWorktreeList     // git worktree list [--porcelain]
)

// ---------------------------------------------------------------- git

// Git global options that take their value as the next argument.
var gitGlobalWithValue = map[string]bool{
	"-C": true, "-c": true, "--git-dir": true, "--work-tree": true,
	"--namespace": true, "--config-env": true, "--exec-path": true,
	"--super-prefix": true,
}

// GitSubcommand returns the subcommand and its index in args (-1 if none).
func GitSubcommand(args []string) (string, int) {
	for i := 0; i < len(args); i++ {
		a := args[i]
		if gitGlobalWithValue[a] {
			i++
			continue
		}
		if strings.HasPrefix(a, "-") {
			continue
		}
		return a, i
	}
	return "", -1
}

// PlanGit translates the arguments of a git call and picks the output mode.
func PlanGit(args []string, d Drives) ([]string, OutputMode) {
	out := make([]string, len(args))
	for i, a := range args {
		out[i] = d.Arg(a)
	}
	sub, idx := GitSubcommand(args)
	mode := OutRaw
	switch sub {
	case "rev-parse":
		mode = OutPathLines
	case "worktree":
		if idx >= 0 && idx+1 < len(args) && args[idx+1] == "list" {
			mode = OutWorktreeList
		}
	}
	return out, mode
}

var worktreeHuman = regexp.MustCompile(`^(/.*?)(\s+[0-9a-f]{7,}\b.*|\s+\(bare\).*)$`)

// RewriteLine applies an output mode to one stdout line (without its "\n").
func (d Drives) RewriteLine(mode OutputMode, line string) string {
	switch mode {
	case OutPathLines:
		if strings.HasPrefix(line, "/") {
			return d.ToWindows(line)
		}
	case OutWorktreeList:
		if strings.HasPrefix(line, "worktree /") {
			return "worktree " + d.ToWindows(line[len("worktree "):])
		}
		if m := worktreeHuman.FindStringSubmatch(line); m != nil {
			return d.ToWindows(m[1]) + m[2]
		}
	}
	return line
}

// ---------------------------------------------------------------- pwsh

func psQuote(s string) string { return "'" + strings.ReplaceAll(s, "'", "''") + "'" }

// PwshPreamble maps the Wine drives as PowerShell drives (so Z:\x and C:\x
// work in every cmdlet), moves to the caller's directory in its Windows form
// (so Get-Location prints Z:/... as a Windows host expects), and wraps
// Start-Job so path arguments reach .NET APIs in native form.
func PwshPreamble(d Drives, nativeCwd string) string {
	var letters []byte
	for l := range d {
		letters = append(letters, l)
	}
	sort.Slice(letters, func(i, j int) bool { return letters[i] < letters[j] })
	var b strings.Builder
	b.WriteString("$global:__wins_drives = @{")
	for i, l := range letters {
		if i > 0 {
			b.WriteString("; ")
		}
		b.WriteString(psQuote(string(l)) + "=" + psQuote(d[l]))
	}
	b.WriteString("}; ")
	// PSReadLine queries the cursor position (ESC[6n) and waits for a reply
	// that a Wine pseudo console never sends, stalling every prompt by
	// seconds. The caller drives the shell programmatically; plain line input
	// is what it expects.
	b.WriteString("Remove-Module PSReadLine -Force -ErrorAction SilentlyContinue; ")
	for _, l := range letters {
		b.WriteString("$null = New-PSDrive -Name " + strings.ToUpper(string(l)) +
			" -PSProvider FileSystem -Root " + psQuote(d[l]) + " -Scope Global -ErrorAction SilentlyContinue; ")
	}
	b.WriteString(`function global:__wins_native($v) { if ($v -is [string] -and $v -match '^(?:\\\\\?\\)?([A-Za-z]):(?:[\\/](.*))?$') { $r = $global:__wins_drives[$Matches[1].ToLower()]; if ($null -ne $r) { $t = ($Matches[2] -replace '\\', '/'); if ($t) { return ($r.TrimEnd('/') + '/' + $t) } else { return $r } } }; return $v }; `)
	b.WriteString(psDotnetProxy)
	b.WriteString("\n")
	b.WriteString(`function global:Start-Job { [CmdletBinding()] param([string]$Name, [scriptblock]$ScriptBlock, [object[]]$ArgumentList, [scriptblock]$InitializationScript, [string]$WorkingDirectory, [object]$InputObject, [string]$FilePath) $p = @{} + $PSBoundParameters; if ($p.ContainsKey('ArgumentList')) { $p['ArgumentList'] = @($ArgumentList | ForEach-Object { __wins_native $_ }) }; if ($p.ContainsKey('WorkingDirectory')) { $p['WorkingDirectory'] = __wins_native $WorkingDirectory } else { $p['WorkingDirectory'] = (Get-Location -PSProvider FileSystem).ProviderPath }; if ($p.ContainsKey('FilePath')) { $p['FilePath'] = __wins_native $FilePath }; Microsoft.PowerShell.Core\Start-Job @p }; `)
	if nativeCwd != "" {
		b.WriteString("Set-Location -LiteralPath " + psQuote(strings.ReplaceAll(d.ToWindows(nativeCwd), "/", `\`)) + " -ErrorAction SilentlyContinue")
	}
	return b.String()
}

type psKind int

const (
	psOther psKind = iota
	psCommand
	psEncoded
	psFile
	psWithValue
	psWorkdir
)

func classifyPs(a string) psKind {
	if len(a) < 2 || (a[0] != '-' && a[0] != '/') {
		return psOther
	}
	x := strings.ToLower(a[1:])
	if strings.HasPrefix(x, "-") { // --command style
		x = x[1:]
	}
	pre := func(full, minimum string) bool {
		return strings.HasPrefix(full, x) && strings.HasPrefix(x, minimum)
	}
	switch {
	case x == "c" || pre("command", "co"):
		return psCommand
	case x == "e" || x == "ec" || pre("encodedcommand", "en"):
		return psEncoded
	case x == "f" || pre("file", "fi"):
		return psFile
	case x == "wd" || pre("workingdirectory", "wo"):
		return psWorkdir
	case x == "ex" || x == "ep" || pre("executionpolicy", "exe") ||
		x == "of" || pre("outputformat", "o") || x == "if" || pre("inputformat", "inp") ||
		x == "w" || pre("windowstyle", "wi") || pre("settingsfile", "se") ||
		pre("custompipename", "cu") || pre("configurationname", "configurationn") ||
		pre("configurationfile", "configurationf"):
		return psWithValue
	}
	return psOther
}

func decodePsBase64(s string) (string, bool) {
	raw, err := base64.StdEncoding.DecodeString(s)
	if err != nil || len(raw)%2 != 0 {
		return "", false
	}
	u := make([]uint16, len(raw)/2)
	for i := range u {
		u[i] = uint16(raw[2*i]) | uint16(raw[2*i+1])<<8
	}
	return string(utf16.Decode(u)), true
}

func encodePsBase64(s string) string {
	u := utf16.Encode([]rune(s))
	raw := make([]byte, 2*len(u))
	for i, c := range u {
		raw[2*i] = byte(c)
		raw[2*i+1] = byte(c >> 8)
	}
	return base64.StdEncoding.EncodeToString(raw)
}

// PlanPwsh rewrites a Windows PowerShell command line for the native pwsh,
// injecting the preamble in front of whatever the caller asked to run.
// stdinPreamble is non-empty when the command is read from stdin ("-Command
// -"): the daemon then writes it to the child's stdin before the caller's.
func PlanPwsh(args []string, d Drives, nativeCwd string) (out []string, stdinPreamble string) {
	pre := PwshPreamble(d, nativeCwd)
	for i := 0; i < len(args); i++ {
		a := args[i]
		switch classifyPs(a) {
		case psWithValue:
			out = append(out, a)
			if i+1 < len(args) {
				out = append(out, args[i+1])
				i++
			}
		case psWorkdir:
			out = append(out, a)
			if i+1 < len(args) {
				out = append(out, d.ToNative(args[i+1]))
				i++
			}
		case psCommand:
			rest := args[i+1:]
			if len(rest) == 1 && rest[0] == "-" {
				return append(out, a, "-"), pre + "\n"
			}
			return append(out, "-Command", pre+"\n"+strings.Join(rest, " ")), ""
		case psEncoded:
			if i+1 < len(args) {
				if text, ok := decodePsBase64(args[i+1]); ok {
					out = append(out, "-EncodedCommand", encodePsBase64(pre+"\n"+text))
					return append(out, args[i+2:]...), ""
				}
			}
			return append(out, args[i:]...), ""
		case psFile:
			if i+1 >= len(args) {
				return append(out, args[i:]...), ""
			}
			return appendFile(out, d, pre, args[i+1], args[i+2:]), ""
		default:
			if !strings.HasPrefix(a, "-") && !strings.HasPrefix(a, "/") {
				// pwsh 7 treats a leading positional argument as -File.
				return appendFile(out, d, pre, a, args[i+1:]), ""
			}
			out = append(out, a)
		}
	}
	// Interactive session: run the preamble and stay.
	return append(out, "-NoExit", "-Command", pre), ""
}

func appendFile(out []string, d Drives, pre, file string, rest []string) []string {
	var b strings.Builder
	b.WriteString(pre + "\n& " + psQuote(d.ToNative(file)))
	for _, r := range rest {
		b.WriteString(" " + psQuote(d.Arg(r)))
	}
	b.WriteString("; exit $LASTEXITCODE")
	return append(out, "-Command", b.String())
}

// GitNulSeparated reports whether the call asks for NUL-terminated records
// (-z after the subcommand), so output rewriting must split on NUL.
func GitNulSeparated(args []string) bool {
	_, idx := GitSubcommand(args)
	if idx < 0 {
		return false
	}
	for _, a := range args[idx+1:] {
		if a == "-z" || a == "--null" {
			return true
		}
	}
	return false
}

// PwshInteractive reports whether a PowerShell command line starts a session
// that stays open for typed input: -NoExit, or nothing to run at all.
func PwshInteractive(args []string) bool {
	runs := false
	for i := 0; i < len(args); i++ {
		a := args[i]
		if len(a) > 1 && (a[0] == '-' || a[0] == '/') {
			x := strings.ToLower(strings.TrimLeft(a, "-/"))
			if len(x) >= 3 && strings.HasPrefix("noexit", x) { // -noe ... -NoExit
				return true
			}
		}
		switch classifyPs(a) {
		case psCommand, psEncoded, psFile:
			runs = true
		case psWithValue, psWorkdir:
			i++
		case psOther:
			if !strings.HasPrefix(a, "-") && !strings.HasPrefix(a, "/") {
				runs = true
			}
		}
		if runs {
			// -NoExit may still follow -Command's text only if it came first,
			// which is the form pwsh itself requires.
			return false
		}
	}
	return true
}
