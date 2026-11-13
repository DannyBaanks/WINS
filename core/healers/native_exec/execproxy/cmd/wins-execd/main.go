//go:build linux

// wins-execd runs native Linux tools on behalf of Windows companions under
// Wine. A companion spawns the WINS stub as git.exe or pwsh.exe; the stub
// connects here over loopback and this daemon runs /usr/bin/git or the native
// pwsh with translated paths, streaming stdio both ways.
//
// Lifetime: it exits when --watch-pid dies, and kills every process group it
// started. A process group is also killed when its stub disconnects (the
// Windows caller killed the stub, e.g. a git status that timed out).
package main

import (
	"bufio"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"

	"wins/execproxy/wire"
)

var (
	traceFlag string
	drives   wire.Drives
	token    string
	tools    = map[string]string{}
	groupsMu sync.Mutex
	groups   = map[int]bool{}
)

// Windows-side variables that must never reach a native process.
var envDeny = map[string]bool{
	"PATH": true, "PATHEXT": true, "COMSPEC": true, "SYSTEMROOT": true, "WINDIR": true,
	"SYSTEMDRIVE": true, "PROGRAMDATA": true, "PROGRAMFILES": true, "PROGRAMFILES(X86)": true,
	"PROGRAMW6432": true, "COMMONPROGRAMFILES": true, "COMMONPROGRAMFILES(X86)": true,
	"COMMONPROGRAMW6432": true, "ALLUSERSPROFILE": true, "APPDATA": true, "LOCALAPPDATA": true,
	"PUBLIC": true, "USERPROFILE": true, "HOMEDRIVE": true, "HOMEPATH": true,
	"USERDOMAIN": true, "COMPUTERNAME": true, "LOGONSERVER": true, "OS": true,
	"NUMBER_OF_PROCESSORS": true, "TEMP": true, "TMP": true, "PSMODULEPATH": true,
	"DRIVERDATA": true, "ONEDRIVE": true, "WINEPATH": true, "WINEDEBUG": true,
	"WINELOADERNOEXEC": true, "WINEDLLOVERRIDES": true, "WINESERVERSOCKET": true,
	"PROMPT": true, "WINS_EXECPROXY": true,
	// Set by the companion shim for the Wine-side git; meaningless natively.
	"GIT_CONFIG_COUNT": true, "GIT_CONFIG_KEY_0": true, "GIT_CONFIG_VALUE_0": true,
	"GIT_CONFIG_KEY_1": true, "GIT_CONFIG_VALUE_1": true,
}

// childEnv overlays the caller's Windows environment on the daemon's own
// native one. notes lists what the overlay added or changed (names only,
// values for GIT_* and LC_*), for the run log.
func childEnv(winEnv []string) (env []string, notes []string) {
	base := map[string]string{}
	var order []string
	for _, kv := range os.Environ() {
		k, v, _ := strings.Cut(kv, "=")
		if _, seen := base[k]; !seen {
			order = append(order, k)
		}
		base[k] = v
	}
	for _, kv := range winEnv {
		k, v, ok := strings.Cut(kv, "=")
		if !ok || k == "" || strings.HasPrefix(k, "=") {
			continue
		}
		up := strings.ToUpper(k)
		if envDeny[up] || strings.HasPrefix(up, "PROCESSOR_") || strings.HasPrefix(up, "WINE") {
			continue
		}
		v = drives.EnvValue(v)
		old, seen := base[k]
		if !seen {
			order = append(order, k)
		}
		if !seen || old != v {
			if strings.HasPrefix(up, "GIT_") || strings.HasPrefix(up, "LC_") || up == "LANG" {
				notes = append(notes, k+"="+v)
			} else {
				notes = append(notes, k)
			}
		}
		base[k] = v
	}
	// Agents and Python's subprocess look for these; make the native tools
	// installed per user reachable even when the desktop started with the
	// bare systemd PATH.
	if home := base["HOME"]; home != "" {
		p := base["PATH"]
		for _, extra := range []string{filepath.Join(home, ".local/bin"), filepath.Join(home, "bin")} {
			if !strings.Contains(":"+p+":", ":"+extra+":") {
				if st, err := os.Stat(extra); err == nil && st.IsDir() {
					p = extra + ":" + p
				}
			}
		}
		base["PATH"] = p
	}
	env = make([]string, 0, len(order))
	for _, k := range order {
		env = append(env, k+"="+base[k])
	}
	return env, notes
}

func lookTool(name string, extraDirs []string) string {
	if p, err := exec.LookPath(name); err == nil {
		return p
	}
	for _, d := range extraDirs {
		p := filepath.Join(d, name)
		if st, err := os.Stat(p); err == nil && !st.IsDir() && st.Mode()&0o111 != 0 {
			return p
		}
	}
	return ""
}

type conn struct {
	c   net.Conn
	r   *bufio.Reader
	wmu sync.Mutex
}

func (k *conn) frame(kind byte, p []byte) error {
	k.wmu.Lock()
	defer k.wmu.Unlock()
	return wire.WriteFrame(k.c, kind, p)
}

func (k *conn) reply(ok bool, msg string) {
	k.wmu.Lock()
	defer k.wmu.Unlock()
	_ = wire.WriteJSONLine(k.c, wire.Reply{OK: ok, Error: msg})
}

func killGroup(pgid int) {
	_ = syscall.Kill(-pgid, syscall.SIGTERM)
	go func() {
		time.Sleep(2 * time.Second)
		_ = syscall.Kill(-pgid, syscall.SIGKILL)
	}()
}

func handle(nc net.Conn) {
	defer nc.Close()
	k := &conn{c: nc, r: bufio.NewReaderSize(nc, 64<<10)}
	_ = nc.SetReadDeadline(time.Now().Add(10 * time.Second))
	var h wire.Hello
	if err := wire.ReadJSONLine(k.r, &h, 4<<20); err != nil {
		log.Printf("bad hello from %s: %v", nc.RemoteAddr(), err)
		return
	}
	_ = nc.SetReadDeadline(time.Time{})
	if subtle.ConstantTimeCompare([]byte(h.Token), []byte(token)) != 1 {
		log.Printf("rejected connection with a wrong token")
		k.reply(false, "wins-execd: bad token")
		return
	}
	tool := strings.ToLower(h.Tool)
	if tool == "powershell" {
		tool = "pwsh"
	}
	bin := tools[tool]
	if bin == "" {
		k.reply(false, "wins-execd: no native "+tool+" on this host")
		return
	}
	cwd := drives.ToNative(h.Cwd)
	if st, err := os.Stat(cwd); err != nil || !st.IsDir() {
		cwd = os.Getenv("HOME")
	}

	var args []string
	mode := wire.OutRaw
	nulSep := false
	stdinPre := ""
	switch tool {
	case "git":
		args, mode = wire.PlanGit(h.Args, drives)
		nulSep = wire.GitNulSeparated(h.Args)
	case "pwsh":
		args, stdinPre = wire.PlanPwsh(h.Args, drives, cwd)
	default:
		args = make([]string, len(h.Args))
		for i, a := range h.Args {
			args[i] = drives.Arg(a)
		}
	}
	// Opt-in I/O trace for interactive tools: touch
	// <log dir>/native-exec.trace-on, remove it to stop. May contain secrets
	// typed into the terminal; the log file is 0600.
	trace := false
	if tool == "pwsh" && traceFlag != "" {
		if _, err := os.Stat(traceFlag); err == nil {
			trace = true
		}
	}
	tr := func(dir string, p []byte) {
		if trace {
			q := fmt.Sprintf("%q", p)
			if len(q) > 4000 {
				q = q[:4000] + "..."
			}
			log.Printf("trace %s %s", dir, q)
		}
	}
	env, notes := childEnv(h.Env)
	log.Printf("run %s tty=%v cwd=%q args=%q env+=%q", tool, h.TTY, cwd, h.Args, notes)
	started := time.Now()
	var firstOut, bytesOut, bytesIn int64 = -1, 0, 0
	var statMu sync.Mutex
	countOut := func(n int) {
		statMu.Lock()
		if firstOut < 0 {
			firstOut = time.Since(started).Milliseconds()
		}
		bytesOut += int64(n)
		statMu.Unlock()
	}

	cmd := exec.Command(bin, args...)
	cmd.Dir = cwd
	cmd.Env = env
	if tool == "git" {
		// The Wine-side callers cannot answer a prompt.
		cmd.Env = append(cmd.Env, "GIT_TERMINAL_PROMPT=0")
	}

	var stdinW io.WriteCloser
	var outputs []io.Reader
	var ptyMaster *os.File
	if h.TTY {
		m, s, err := openPty()
		if err != nil {
			k.reply(false, "wins-execd: pty: "+err.Error())
			return
		}
		ptyMaster = m
		if h.Cols > 0 && h.Rows > 0 {
			setWinsize(m, h.Cols, h.Rows)
		}
		cmd.Stdin, cmd.Stdout, cmd.Stderr = s, s, s
		cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true, Setctty: true, Ctty: 0}
		cmd.Env = append(cmd.Env, "TERM=xterm-256color")
		if err := cmd.Start(); err != nil {
			s.Close()
			m.Close()
			k.reply(false, "wins-execd: start: "+err.Error())
			return
		}
		s.Close()
		stdinW = m
		outputs = []io.Reader{m}
	} else {
		cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
		in, err := cmd.StdinPipe()
		if err != nil {
			k.reply(false, err.Error())
			return
		}
		so, _ := cmd.StdoutPipe()
		se, _ := cmd.StderrPipe()
		if err := cmd.Start(); err != nil {
			k.reply(false, "wins-execd: start: "+err.Error())
			return
		}
		stdinW = in
		outputs = []io.Reader{so, se}
	}
	pgid := cmd.Process.Pid
	groupsMu.Lock()
	groups[pgid] = true
	groupsMu.Unlock()
	defer func() {
		groupsMu.Lock()
		delete(groups, pgid)
		groupsMu.Unlock()
	}()
	k.reply(true, "")

	if stdinPre != "" {
		_, _ = io.WriteString(stdinW, stdinPre)
	}

	// stub -> child
	exited := make(chan struct{})
	go func() {
		for {
			kind, p, err := wire.ReadFrame(k.r)
			if err != nil {
				select {
				case <-exited:
				default:
					log.Printf("stub for pid %d went away (%v); killing its group", pgid, err)
					killGroup(pgid)
				}
				return
			}
			switch kind {
			case wire.Stdin:
				statMu.Lock()
				bytesIn += int64(len(p))
				statMu.Unlock()
				tr("in ", p)
				if _, err := stdinW.Write(p); err != nil && ptyMaster == nil {
					stdinW.Close()
				}
			case wire.StdinEOF:
				if ptyMaster == nil {
					stdinW.Close()
				} else {
					_, _ = ptyMaster.Write([]byte{4}) // ^D
				}
			case wire.Signal:
				if len(p) == 1 && p[0] == 2 {
					// Ctrl+C at the Windows console: interrupt the whole
					// foreground group, as a terminal would.
					_ = syscall.Kill(-pgid, syscall.SIGINT)
				}
			case wire.Resize:
				if ptyMaster != nil {
					c, r := wire.ParseResize(p)
					setWinsize(ptyMaster, c, r)
				}
			}
		}
	}()

	// child -> stub
	var wg sync.WaitGroup
	for i, rd := range outputs {
		kind := wire.Stdout
		if i == 1 {
			kind = wire.Stderr
		}
		wg.Add(1)
		go func(rd io.Reader, kind byte) {
			defer wg.Done()
			if kind == wire.Stdout && mode != wire.OutRaw {
				sc := bufio.NewReader(rd)
				sep := byte('\n')
				if nulSep {
					sep = 0
				}
				for {
					line, err := sc.ReadString(sep)
					if line != "" {
						body := strings.TrimSuffix(line, string(sep))
						term := len(body) != len(line)
						body = strings.TrimSuffix(body, "\r")
						out := drives.RewriteLine(mode, body)
						if term {
							out += string(sep)
						}
						countOut(len(out))
						if k.frame(kind, []byte(out)) != nil {
							return
						}
					}
					if err != nil {
						return
					}
				}
			}
			buf := make([]byte, 32<<10)
			for {
				n, err := rd.Read(buf)
				if n > 0 {
					countOut(n)
					tr("out", buf[:n])
					if k.frame(kind, buf[:n]) != nil {
						return
					}
				}
				if err != nil {
					return
				}
			}
		}(rd, kind)
	}

	var waitErr error
	if ptyMaster != nil {
		// A pty master never reports EOF while anything holds the slave, so
		// wait for the child first, then drain what it printed last.
		waitErr = cmd.Wait()
		close(exited)
		_ = ptyMaster.SetReadDeadline(time.Now().Add(500 * time.Millisecond))
		wg.Wait()
		ptyMaster.Close()
	} else {
		// Wait closes the pipes as soon as the child exits, so every byte must
		// be read before it is called.
		wg.Wait()
		close(exited)
		waitErr = cmd.Wait()
	}
	code := 0
	if waitErr != nil {
		var ee *exec.ExitError
		if errors.As(waitErr, &ee) {
			if ws, ok := ee.Sys().(syscall.WaitStatus); ok && ws.Signaled() {
				code = 128 + int(ws.Signal())
			} else {
				code = ee.ExitCode()
			}
		} else {
			code = 127
		}
	}
	// Whatever the child left running in its group goes with it.
	_ = syscall.Kill(-pgid, syscall.SIGKILL)
	_ = k.frame(wire.Exit, wire.ExitPayload(code))
	statMu.Lock()
	log.Printf("exit %s pid=%d code=%d ms=%d first_out_ms=%d out=%d in=%d", tool, pgid, code,
		time.Since(started).Milliseconds(), firstOut, bytesOut, bytesIn)
	statMu.Unlock()
}

func main() {
	cfgPath := flag.String("config", "", "where to publish {addr,token} for the stubs (required)")
	watch := flag.Int("watch-pid", 0, "exit when this process is gone")
	logPath := flag.String("log", "", "log file (default stderr)")
	prefix := flag.String("prefix", "", "Wine prefix (default $WINEPREFIX or ~/.wine)")
	flag.Parse()
	if *cfgPath == "" {
		fmt.Fprintln(os.Stderr, "wins-execd: --config is required")
		os.Exit(2)
	}
	if *logPath != "" {
		traceFlag = filepath.Join(filepath.Dir(*logPath), "native-exec.trace-on")
		if f, err := os.OpenFile(*logPath, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600); err == nil {
			log.SetOutput(f)
		}
	}
	log.SetFlags(log.LstdFlags | log.Lmicroseconds)
	home, _ := os.UserHomeDir()
	if *prefix == "" {
		*prefix = os.Getenv("WINEPREFIX")
	}
	if *prefix == "" {
		*prefix = filepath.Join(home, ".wine")
	}
	drives = wire.LoadDrives(*prefix)
	// Whatever the launcher leaked to us must not reach git/pwsh children.
	if ents, err := os.ReadDir("/proc/self/fd"); err == nil {
		for _, e := range ents {
			var fd int
			if _, err := fmt.Sscanf(e.Name(), "%d", &fd); err == nil && fd > 2 {
				syscall.CloseOnExec(fd)
			}
		}
	}
	// The companion shim exports these for the Wine-side MinGit
	// (safe.directory=*, core.fileMode=false); native git must not inherit them.
	for _, kv := range os.Environ() {
		k, _, _ := strings.Cut(kv, "=")
		if k == "GIT_CONFIG_COUNT" || strings.HasPrefix(k, "GIT_CONFIG_KEY_") || strings.HasPrefix(k, "GIT_CONFIG_VALUE_") {
			os.Unsetenv(k)
		}
	}

	extra := []string{filepath.Join(home, ".local/bin"), "/usr/local/bin", "/usr/bin", "/snap/bin", "/opt/microsoft/powershell/7"}
	tools["git"] = lookTool("git", extra)
	tools["pwsh"] = lookTool("pwsh", extra)
	log.Printf("start pid=%d prefix=%s git=%q pwsh=%q", os.Getpid(), *prefix, tools["git"], tools["pwsh"])

	var raw [32]byte
	if _, err := rand.Read(raw[:]); err != nil {
		log.Fatal(err)
	}
	token = hex.EncodeToString(raw[:])

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		log.Fatal(err)
	}
	tmp := *cfgPath + ".tmp"
	f, err := os.OpenFile(tmp, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		log.Fatal(err)
	}
	_ = wire.WriteJSONLine(f, wire.Config{Addr: ln.Addr().String(), Token: token, Pid: os.Getpid()})
	f.Close()
	if err := os.Rename(tmp, *cfgPath); err != nil {
		log.Fatal(err)
	}

	shutdown := func(why string) {
		log.Printf("shutdown: %s", why)
		groupsMu.Lock()
		for g := range groups {
			_ = syscall.Kill(-g, syscall.SIGKILL)
		}
		groupsMu.Unlock()
		_ = os.Remove(*cfgPath)
		os.Exit(0)
	}
	if *watch > 0 {
		go func() {
			for {
				time.Sleep(2 * time.Second)
				if err := syscall.Kill(*watch, 0); err != nil && errors.Is(err, syscall.ESRCH) {
					shutdown(fmt.Sprintf("watched pid %d is gone", *watch))
				}
			}
		}()
	}
	sig := make(chan os.Signal, 1)
	signalNotify(sig)
	go func() { s := <-sig; shutdown("signal " + s.String()) }()

	for {
		c, err := ln.Accept()
		if err != nil {
			log.Printf("accept: %v", err)
			time.Sleep(100 * time.Millisecond)
			continue
		}
		go handle(c)
	}
}
