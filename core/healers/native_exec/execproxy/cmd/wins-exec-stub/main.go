//go:build windows

// wins-exec-stub is copied as git.exe / pwsh.exe / powershell.exe into a
// directory that is first on WINEPATH. A Windows companion under Wine spawns
// it like the real tool; it forwards argv, cwd, environment and stdio to
// wins-execd, which runs the native Linux tool.
//
// The tool is the stub's own file name. The daemon address and token are in
// execproxy.json next to the stub. If the daemon is unreachable, git falls
// back to the Windows git named by WINS_EXECPROXY_FALLBACK_GIT (MinGit).
package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"wins/execproxy/wire"
)

var (
	kernel32                       = syscall.NewLazyDLL("kernel32.dll")
	procGetConsoleMode             = kernel32.NewProc("GetConsoleMode")
	procSetConsoleMode             = kernel32.NewProc("SetConsoleMode")
	procGetConsoleScreenBufferInfo = kernel32.NewProc("GetConsoleScreenBufferInfo")
	procSetConsoleCP               = kernel32.NewProc("SetConsoleCP")
	procSetConsoleOutputCP         = kernel32.NewProc("SetConsoleOutputCP")
)

const (
	enableProcessedInput      = 0x0001
	enableLineInput           = 0x0002
	enableEchoInput           = 0x0004
	enableVirtualTerminalIn   = 0x0200
	enableProcessedOutput     = 0x0001
	enableVirtualTerminalProc = 0x0004
	disableNewlineAutoReturn  = 0x0008
)

func consoleMode(h syscall.Handle) (uint32, bool) {
	var m uint32
	r, _, _ := procGetConsoleMode.Call(uintptr(h), uintptr(unsafe.Pointer(&m)))
	return m, r != 0
}

func setConsoleMode(h syscall.Handle, m uint32) {
	procSetConsoleMode.Call(uintptr(h), uintptr(m))
}

type smallRect struct{ Left, Top, Right, Bottom int16 }
type csbi struct {
	SizeX, SizeY     int16
	CurX, CurY       int16
	Attributes       uint16
	Window           smallRect
	MaxX, MaxY       int16
}

func windowSize(h syscall.Handle) (int, int) {
	var info csbi
	r, _, _ := procGetConsoleScreenBufferInfo.Call(uintptr(h), uintptr(unsafe.Pointer(&info)))
	if r == 0 {
		return 0, 0
	}
	return int(info.Window.Right-info.Window.Left) + 1, int(info.Window.Bottom-info.Window.Top) + 1
}

func toolName() string {
	exe, err := os.Executable()
	if err != nil {
		exe = os.Args[0]
	}
	base := strings.ToLower(filepath.Base(exe))
	return strings.TrimSuffix(base, ".exe")
}

func loadConfig() (wire.Config, error) {
	var cfg wire.Config
	path := os.Getenv("WINS_EXECPROXY_CONFIG")
	if path == "" {
		exe, err := os.Executable()
		if err != nil {
			return cfg, err
		}
		path = filepath.Join(filepath.Dir(exe), "execproxy.json")
	}
	b, err := os.ReadFile(path)
	if err != nil {
		return cfg, err
	}
	return cfg, json.Unmarshal(b, &cfg)
}

func fallback(tool string, why error) int {
	if tool == "git" {
		if g := os.Getenv("WINS_EXECPROXY_FALLBACK_GIT"); g != "" {
			c := exec.Command(g, os.Args[1:]...)
			c.Stdin, c.Stdout, c.Stderr = os.Stdin, os.Stdout, os.Stderr
			if err := c.Run(); err != nil {
				if ee, ok := err.(*exec.ExitError); ok {
					return ee.ExitCode()
				}
				fmt.Fprintf(os.Stderr, "wins-exec-stub: fallback git: %v\n", err)
				return 127
			}
			return 0
		}
	}
	fmt.Fprintf(os.Stderr, "wins-exec-stub: native %s unavailable: %v\n", tool, why)
	return 127
}

func main() { os.Exit(run()) }

func run() int {
	tool := toolName()
	cfg, err := loadConfig()
	if err != nil {
		return fallback(tool, err)
	}
	nc, err := net.DialTimeout("tcp", cfg.Addr, 3*time.Second)
	if err != nil {
		return fallback(tool, err)
	}
	defer nc.Close()

	stdin := syscall.Handle(os.Stdin.Fd())
	stdout := syscall.Handle(os.Stdout.Fd())
	inMode, inIsCon := consoleMode(stdin)
	outMode, outIsCon := consoleMode(stdout)
	tty := inIsCon && outIsCon
	// Under Wine a process started inside a pseudo console (ConPTY) inherits
	// its parent's std handles (pipes) instead of the console's, so the
	// terminal never reaches it. An interactive shell then talks to the
	// console it is attached to through CONIN$/CONOUT$, in the console's own
	// line mode: the pseudo console echoes and edits the line exactly as on
	// Windows, and the native shell runs on plain pipes (no line editor that
	// would query a cursor position the Wine console never reports).
	consoleLines := false
	var conIn, conOut syscall.Handle
	if !tty && (tool == "pwsh" || tool == "powershell") && wire.PwshInteractive(os.Args[1:]) {
		if ci, co, ok := openConsole(); ok {
			conIn, conOut, consoleLines = ci, co, true
		}
	}
	cwd, _ := os.Getwd()
	h := wire.Hello{V: wire.Version, Token: cfg.Token, Tool: tool, Args: os.Args[1:], Cwd: cwd, Env: os.Environ(), TTY: tty}
	if tty {
		h.Cols, h.Rows = windowSize(stdout)
		procSetConsoleCP.Call(65001)
		procSetConsoleOutputCP.Call(65001)
		setConsoleMode(stdin, (inMode|enableVirtualTerminalIn)&^(enableLineInput|enableEchoInput|enableProcessedInput))
		setConsoleMode(stdout, outMode|enableProcessedOutput|enableVirtualTerminalProc|disableNewlineAutoReturn)
		defer setConsoleMode(stdin, inMode)
		defer setConsoleMode(stdout, outMode)
	}
	if err := wire.WriteJSONLine(nc, h); err != nil {
		return fallback(tool, err)
	}
	r := bufio.NewReaderSize(nc, 64<<10)
	var rep wire.Reply
	if err := wire.ReadJSONLine(r, &rep, 1<<16); err != nil {
		return fallback(tool, err)
	}
	if !rep.OK {
		fmt.Fprintln(os.Stderr, rep.Error)
		return 127
	}

	var wmu sync.Mutex
	send := func(kind byte, p []byte) error {
		wmu.Lock()
		defer wmu.Unlock()
		return wire.WriteFrame(nc, kind, p)
	}
	var in io.Reader = os.Stdin
	var out io.Writer = os.Stdout
	var errOut io.Writer = os.Stderr
	if tty {
		in, out = handleIO{stdin}, handleIO{stdout}
	}
	if consoleLines {
		procSetConsoleCP.Call(65001)
		procSetConsoleOutputCP.Call(65001)
		in, out, errOut = handleIO{conIn}, handleIO{conOut}, handleIO{conOut}
		// Ctrl+C reaches every process on the console; forward it instead of
		// letting it kill the stub.
		sigs := make(chan os.Signal, 4)
		signal.Notify(sigs, os.Interrupt)
		go func() {
			for range sigs {
				_ = send(wire.Signal, []byte{2})
			}
		}()
	}
	go func() {
		buf := make([]byte, 32<<10)
		for {
			n, err := in.Read(buf)
			if n > 0 {
				chunk := buf[:n]
				if consoleLines {
					// Console line input ends in CRLF; the native shell reads LF.
					chunk = bytes.ReplaceAll(chunk, []byte("\r\n"), []byte("\n"))
				}
				if send(wire.Stdin, chunk) != nil {
					return
				}
			}
			if err != nil {
				_ = send(wire.StdinEOF, nil)
				return
			}
		}
	}()
	if tty {
		go func() {
			c, rw := h.Cols, h.Rows
			for {
				time.Sleep(300 * time.Millisecond)
				nc2, nr := windowSize(stdout)
				if nc2 > 0 && (nc2 != c || nr != rw) {
					c, rw = nc2, nr
					if send(wire.Resize, wire.ResizePayload(c, rw)) != nil {
						return
					}
				}
			}
		}()
	}
	for {
		kind, p, err := wire.ReadFrame(r)
		if err != nil {
			if err == io.EOF {
				fmt.Fprintln(os.Stderr, "wins-exec-stub: daemon closed the connection")
			} else {
				fmt.Fprintf(os.Stderr, "wins-exec-stub: %v\n", err)
			}
			return 1
		}
		switch kind {
		case wire.Stdout:
			_, _ = out.Write(p)
		case wire.Stderr:
			_, _ = errOut.Write(p)
		case wire.Exit:
			return wire.ParseExit(p)
		}
	}
}

// handleIO reads and writes a console handle as raw bytes (UTF-8 once the
// console code pages are 65001), bypassing os.File's UTF-16 console path.
type handleIO struct{ h syscall.Handle }

func (x handleIO) Read(p []byte) (int, error) {
	var n uint32
	if err := syscall.ReadFile(x.h, p, &n, nil); err != nil {
		return int(n), err
	}
	if n == 0 {
		return 0, io.EOF
	}
	return int(n), nil
}

func (x handleIO) Write(p []byte) (int, error) {
	total := 0
	for total < len(p) {
		var n uint32
		if err := syscall.WriteFile(x.h, p[total:], &n, nil); err != nil {
			return total, err
		}
		if n == 0 {
			return total, io.ErrShortWrite
		}
		total += int(n)
	}
	return total, nil
}

func openConsole() (syscall.Handle, syscall.Handle, bool) {
	open := func(name string) syscall.Handle {
		p, _ := syscall.UTF16PtrFromString(name)
		h, err := syscall.CreateFile(p, syscall.GENERIC_READ|syscall.GENERIC_WRITE,
			syscall.FILE_SHARE_READ|syscall.FILE_SHARE_WRITE, nil, syscall.OPEN_EXISTING, 0, 0)
		if err != nil {
			return syscall.InvalidHandle
		}
		return h
	}
	ci, co := open("CONIN$"), open("CONOUT$")
	if ci == syscall.InvalidHandle || co == syscall.InvalidHandle {
		return 0, 0, false
	}
	if _, ok := consoleMode(ci); !ok {
		return 0, 0, false
	}
	if _, ok := consoleMode(co); !ok {
		return 0, 0, false
	}
	return ci, co, true
}
