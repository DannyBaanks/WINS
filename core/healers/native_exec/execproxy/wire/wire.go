// Package wire is the protocol between the Windows stub (a PE that a Wine
// companion spawns as git.exe / pwsh.exe) and the native Linux daemon that
// runs the real tool.
//
// A connection carries exactly one process:
//
//	stub -> daemon   one JSON line: Hello
//	daemon -> stub   one JSON line: Reply
//	both ways        frames: [1 byte kind][4 byte big-endian length][payload]
//
// Kinds stub->daemon: Stdin, StdinEOF, Resize, Signal. Kinds daemon->stub: Stdout,
// Stderr, Exit. Closing the connection from the stub side means "the Windows
// process is gone": the daemon then kills the native process group.
package wire

import (
	"bufio"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
)

const Version = 1

// MaxFrame bounds a single frame so a corrupt stream cannot make either side
// allocate without limit.
const MaxFrame = 1 << 20

const (
	Stdin    byte = 'i'
	StdinEOF byte = 'e'
	Resize   byte = 'r'
	Signal   byte = 's' // payload: one byte, 2 = interrupt (Ctrl+C)
	Stdout   byte = 'o'
	Stderr   byte = 'E'
	Exit     byte = 'x'
)

type Hello struct {
	V     int      `json:"v"`
	Token string   `json:"token"`
	Tool  string   `json:"tool"`
	Args  []string `json:"args"`
	Cwd   string   `json:"cwd"`
	Env   []string `json:"env"`
	TTY   bool     `json:"tty"`
	Cols  int      `json:"cols,omitempty"`
	Rows  int      `json:"rows,omitempty"`
}

type Reply struct {
	OK    bool   `json:"ok"`
	Error string `json:"error,omitempty"`
}

// Config is what the daemon publishes for the stubs (next to them, 0600).
type Config struct {
	Addr  string `json:"addr"`
	Token string `json:"token"`
	Pid   int    `json:"pid"`
}

func WriteJSONLine(w io.Writer, v any) error {
	b, err := json.Marshal(v)
	if err != nil {
		return err
	}
	b = append(b, '\n')
	_, err = w.Write(b)
	return err
}

// ReadJSONLine reads one newline-terminated JSON value. The reader must be the
// same bufio.Reader that is used for the frames that follow.
func ReadJSONLine(r *bufio.Reader, v any, limit int) error {
	var line []byte
	for {
		chunk, isPrefix, err := r.ReadLine()
		if err != nil {
			return err
		}
		line = append(line, chunk...)
		if len(line) > limit {
			return errors.New("wire: header line too long")
		}
		if !isPrefix {
			break
		}
	}
	return json.Unmarshal(line, v)
}

func WriteFrame(w io.Writer, kind byte, payload []byte) error {
	if len(payload) > MaxFrame {
		return fmt.Errorf("wire: frame of %d bytes exceeds limit", len(payload))
	}
	var hdr [5]byte
	hdr[0] = kind
	binary.BigEndian.PutUint32(hdr[1:], uint32(len(payload)))
	if _, err := w.Write(hdr[:]); err != nil {
		return err
	}
	if len(payload) == 0 {
		return nil
	}
	_, err := w.Write(payload)
	return err
}

func ReadFrame(r io.Reader) (byte, []byte, error) {
	var hdr [5]byte
	if _, err := io.ReadFull(r, hdr[:]); err != nil {
		return 0, nil, err
	}
	n := binary.BigEndian.Uint32(hdr[1:])
	if n > MaxFrame {
		return 0, nil, fmt.Errorf("wire: frame of %d bytes exceeds limit", n)
	}
	buf := make([]byte, n)
	if _, err := io.ReadFull(r, buf); err != nil {
		return 0, nil, err
	}
	return hdr[0], buf, nil
}

func ExitPayload(code int) []byte {
	var b [4]byte
	binary.BigEndian.PutUint32(b[:], uint32(int32(code)))
	return b[:]
}

func ParseExit(p []byte) int {
	if len(p) != 4 {
		return 1
	}
	return int(int32(binary.BigEndian.Uint32(p)))
}

func ResizePayload(cols, rows int) []byte {
	var b [4]byte
	binary.BigEndian.PutUint16(b[0:], uint16(cols))
	binary.BigEndian.PutUint16(b[2:], uint16(rows))
	return b[:]
}

func ParseResize(p []byte) (cols, rows int) {
	if len(p) != 4 {
		return 0, 0
	}
	return int(binary.BigEndian.Uint16(p[0:])), int(binary.BigEndian.Uint16(p[2:]))
}
