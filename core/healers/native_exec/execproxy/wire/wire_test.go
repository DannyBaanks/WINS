package wire

import (
	"bufio"
	"bytes"
	"strings"
	"testing"
)

var testDrives = Drives{'z': "/", 'c': "/home/u/.wine/drive_c"}

func TestToNative(t *testing.T) {
	cases := map[string]string{
		`Z:\home\u\repo`:           "/home/u/repo",
		`z:/home/u/repo`:           "/home/u/repo",
		`Z:\`:                      "/",
		`Z:`:                       "/",
		`C:\users\u\AppData\x.log`: "/home/u/.wine/drive_c/users/u/AppData/x.log",
		`\\?\Z:\home\u`:            "/home/u",
		`relative\path`:            `relative\path`,
		`HEAD:src/x`:               `HEAD:src/x`,
		`Q:\unknown`:               `Q:\unknown`,
		`/already/native`:          `/already/native`,
	}
	for in, want := range cases {
		if got := testDrives.ToNative(in); got != want {
			t.Errorf("ToNative(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestToWindows(t *testing.T) {
	cases := map[string]string{
		"/home/u/repo":                  "Z:/home/u/repo",
		"/":                             "Z:/",
		"/home/u/.wine/drive_c/users/u": "C:/users/u",
		"/home/u/.wine/drive_c":         "C:/",
		"/home/u/.wine/drive_cx":        "Z:/home/u/.wine/drive_cx",
		"relative":                      "relative",
	}
	for in, want := range cases {
		if got := testDrives.ToWindows(in); got != want {
			t.Errorf("ToWindows(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestArgAndEnv(t *testing.T) {
	if got := testDrives.Arg(`--git-dir=Z:\r\.git`); got != "--git-dir=/r/.git" {
		t.Errorf("Arg option form: %q", got)
	}
	if got := testDrives.Arg("--format=%h%x00%s"); got != "--format=%h%x00%s" {
		t.Errorf("Arg must leave non-path options alone: %q", got)
	}
	if got := testDrives.EnvValue(`Z:\a;Z:\b`); got != "/a:/b" {
		t.Errorf("EnvValue list: %q", got)
	}
	if got := testDrives.EnvValue(`Z:\a;plain`); got != `Z:\a;plain` {
		t.Errorf("EnvValue mixed list must stay: %q", got)
	}
}

func TestPlanGit(t *testing.T) {
	args, mode := PlanGit([]string{"--no-optional-locks", "-C", `Z:\home\u\r`, "rev-parse", "--show-toplevel"}, testDrives)
	if args[2] != "/home/u/r" || mode != OutPathLines {
		t.Fatalf("rev-parse plan: %q %v", args, mode)
	}
	_, mode = PlanGit([]string{"-C", `Z:\r`, "worktree", "list", "--porcelain", "-z"}, testDrives)
	if mode != OutWorktreeList {
		t.Fatalf("worktree list mode: %v", mode)
	}
	_, mode = PlanGit([]string{"-C", `Z:\r`, "status", "--porcelain=v2"}, testDrives)
	if mode != OutRaw {
		t.Fatalf("status must be raw: %v", mode)
	}
	if sub, _ := GitSubcommand([]string{"-c", "core.x=1", "--git-dir", "/g", "log"}); sub != "log" {
		t.Fatalf("subcommand after valued globals: %q", sub)
	}
	if !GitNulSeparated([]string{"-C", "x", "worktree", "list", "--porcelain", "-z"}) {
		t.Fatal("-z not detected")
	}
	if GitNulSeparated([]string{"-z", "status"}) {
		t.Fatal("-z before the subcommand is not a record separator flag")
	}
}

func TestRewriteLine(t *testing.T) {
	if got := testDrives.RewriteLine(OutWorktreeList, "worktree /home/u/r"); got != "worktree Z:/home/u/r" {
		t.Errorf("porcelain: %q", got)
	}
	if got := testDrives.RewriteLine(OutWorktreeList, "/home/u/r  eabc05c [master]"); got != "Z:/home/u/r  eabc05c [master]" {
		t.Errorf("human: %q", got)
	}
	if got := testDrives.RewriteLine(OutWorktreeList, "HEAD eabc05ce"); got != "HEAD eabc05ce" {
		t.Errorf("non-path line changed: %q", got)
	}
	if got := testDrives.RewriteLine(OutPathLines, "a1b2c3"); got != "a1b2c3" {
		t.Errorf("hash changed: %q", got)
	}
}

func TestPlanPwsh(t *testing.T) {
	out, sp := PlanPwsh([]string{"-NoLogo", "-NoProfile"}, testDrives, "/home/u")
	if sp != "" || out[len(out)-3] != "-NoExit" || out[len(out)-2] != "-Command" {
		t.Fatalf("interactive: %q", out)
	}
	if !strings.Contains(out[len(out)-1], `Set-Location -LiteralPath 'Z:\home\u'`) {
		t.Fatalf("preamble must move to the Windows form of cwd: %q", out[len(out)-1])
	}
	out, _ = PlanPwsh([]string{"-NoProfile", "-Command", "Get-Date;", "exit", "3"}, testDrives, "")
	if out[1] != "-Command" || !strings.HasSuffix(out[2], "\nGet-Date; exit 3") {
		t.Fatalf("command: %q", out)
	}
	enc := encodePsBase64("Write-Output 'hi'")
	out, _ = PlanPwsh([]string{"-NoProfile", "-EncodedCommand", enc}, testDrives, "")
	text, ok := decodePsBase64(out[2])
	if !ok || !strings.HasSuffix(text, "\nWrite-Output 'hi'") || !strings.Contains(text, "New-PSDrive -Name Z") {
		t.Fatalf("encoded: %q", text)
	}
	out, _ = PlanPwsh([]string{"-File", `C:\t\s.ps1`, `Z:\a b`, "x'y"}, testDrives, "")
	if !strings.HasSuffix(out[1], `& '/home/u/.wine/drive_c/t/s.ps1' '/a b' 'x''y'; exit $LASTEXITCODE`) {
		t.Fatalf("file: %q", out)
	}
	_, sp = PlanPwsh([]string{"-Command", "-"}, testDrives, "")
	if !strings.HasSuffix(sp, "\n") || !strings.Contains(sp, "New-PSDrive") {
		t.Fatalf("stdin preamble: %q", sp)
	}
	out, _ = PlanPwsh([]string{"-ExecutionPolicy", "Bypass", "-c", "1"}, testDrives, "")
	if out[0] != "-ExecutionPolicy" || out[1] != "Bypass" || out[2] != "-Command" {
		t.Fatalf("valued option: %q", out)
	}
}

func TestFrames(t *testing.T) {
	var buf bytes.Buffer
	_ = WriteJSONLine(&buf, Hello{V: Version, Tool: "git", Args: []string{"a\nb"}})
	_ = WriteFrame(&buf, Stdout, []byte("x"))
	_ = WriteFrame(&buf, Exit, ExitPayload(-2))
	r := bufio.NewReader(&buf)
	var h Hello
	if err := ReadJSONLine(r, &h, 1<<16); err != nil || h.Args[0] != "a\nb" {
		t.Fatalf("hello: %v %q", err, h.Args)
	}
	k, p, err := ReadFrame(r)
	if err != nil || k != Stdout || string(p) != "x" {
		t.Fatalf("frame: %v %c %q", err, k, p)
	}
	k, p, _ = ReadFrame(r)
	if k != Exit || ParseExit(p) != -2 {
		t.Fatalf("exit: %c %d", k, ParseExit(p))
	}
	if c, rw := ParseResize(ResizePayload(120, 40)); c != 120 || rw != 40 {
		t.Fatalf("resize: %d %d", c, rw)
	}
	if err := WriteFrame(&buf, Stdout, make([]byte, MaxFrame+1)); err == nil {
		t.Fatal("oversized frame accepted")
	}
}

func TestPwshInteractive(t *testing.T) {
	cases := []struct {
		args []string
		want bool
	}{
		{[]string{"-NoLogo", "-NoProfile"}, true},
		{[]string{"-NoProfile", "-NoLogo", "-NoExit", "-Command", "[Console]::OutputEncoding = 1"}, true},
		{[]string{"-NoProfile", "-NonInteractive", "-Command", "Get-Date"}, false},
		{[]string{"-File", "x.ps1"}, false},
		{[]string{"-ExecutionPolicy", "Bypass", "-noe"}, true},
		{[]string{"script.ps1"}, false},
	}
	for _, c := range cases {
		if got := PwshInteractive(c.args); got != c.want {
			t.Errorf("PwshInteractive(%q) = %v, want %v", c.args, got, c.want)
		}
	}
}
