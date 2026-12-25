package wire

import (
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// Drives maps a lower-case drive letter to the native directory it stands for
// inside the Wine prefix ("z" -> "/", "c" -> "<prefix>/drive_c").
type Drives map[byte]string

// LoadDrives reads <prefix>/dosdevices. Missing entries fall back to the Wine
// defaults so that a half-initialised prefix still translates Z: and C:.
func LoadDrives(prefix string) Drives {
	d := Drives{}
	entries, _ := os.ReadDir(filepath.Join(prefix, "dosdevices"))
	for _, e := range entries {
		name := strings.ToLower(e.Name())
		if len(name) != 2 || name[1] != ':' || name[0] < 'a' || name[0] > 'z' {
			continue
		}
		target, err := filepath.EvalSymlinks(filepath.Join(prefix, "dosdevices", e.Name()))
		if err != nil {
			continue
		}
		d[name[0]] = target
	}
	if _, ok := d['z']; !ok {
		d['z'] = "/"
	}
	if _, ok := d['c']; !ok {
		d['c'] = filepath.Join(prefix, "drive_c")
	}
	return d
}

func isLetter(b byte) bool { return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') }

// IsWinAbs reports whether s is a drive-absolute Windows path ("Z:\x", "z:/x",
// "Z:" alone, or the same behind a \\?\ prefix).
func IsWinAbs(s string) bool {
	s = strings.TrimPrefix(s, `\\?\`)
	if len(s) < 2 || !isLetter(s[0]) || s[1] != ':' {
		return false
	}
	return len(s) == 2 || s[2] == '\\' || s[2] == '/'
}

// ToNative turns a drive-absolute Windows path into the native path. Anything
// else (relative paths, unknown drives, plain words) is returned unchanged.
func (d Drives) ToNative(s string) string {
	if !IsWinAbs(s) {
		return s
	}
	s = strings.TrimPrefix(s, `\\?\`)
	root, ok := d[s[0]|0x20]
	if !ok {
		return s
	}
	rest := strings.ReplaceAll(s[2:], `\`, "/")
	if rest == "" || rest == "/" {
		return root
	}
	return filepath.Join(root, rest)
}

// ToWindows turns an absolute native path into a Windows path with forward
// slashes (the form Git for Windows prints). The most specific drive wins, so
// a path inside drive_c comes back as C:/..., everything else as Z:/....
func (d Drives) ToWindows(p string) string {
	if !strings.HasPrefix(p, "/") {
		return p
	}
	type cand struct {
		letter byte
		root   string
	}
	var cs []cand
	for l, r := range d {
		cs = append(cs, cand{l, r})
	}
	sort.Slice(cs, func(i, j int) bool {
		if len(cs[i].root) != len(cs[j].root) {
			return len(cs[i].root) > len(cs[j].root)
		}
		return cs[i].letter > cs[j].letter // z before c for equal roots
	})
	for _, c := range cs {
		root := strings.TrimSuffix(c.root, "/")
		if root == "" { // "/"
			return strings.ToUpper(string(c.letter)) + ":" + p
		}
		if p == root || strings.HasPrefix(p, root+"/") {
			rest := strings.TrimPrefix(p, root)
			if rest == "" {
				rest = "/"
			}
			return strings.ToUpper(string(c.letter)) + ":" + rest
		}
	}
	return p
}

// Arg translates one command-line argument: a bare Windows path, or the value
// of a "--option=path" argument.
func (d Drives) Arg(a string) string {
	if IsWinAbs(a) {
		return d.ToNative(a)
	}
	if strings.HasPrefix(a, "-") {
		if i := strings.IndexByte(a, '='); i > 0 && IsWinAbs(a[i+1:]) {
			return a[:i+1] + d.ToNative(a[i+1:])
		}
	}
	return a
}

// EnvValue translates a single path or a ';'-separated list made only of
// Windows paths (the list then uses ':' like a native PATH-style variable).
func (d Drives) EnvValue(v string) string {
	if strings.Contains(v, ";") {
		parts := strings.Split(v, ";")
		for _, p := range parts {
			if !IsWinAbs(p) {
				return v
			}
		}
		for i, p := range parts {
			parts[i] = d.ToNative(p)
		}
		return strings.Join(parts, ":")
	}
	if IsWinAbs(v) {
		return d.ToNative(v)
	}
	return v
}
