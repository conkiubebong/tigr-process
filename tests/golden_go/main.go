// Golden driver for tigr-process: runs tests/cases.txt with Go's os/exec and
// prints one line per case in the format of tests/golden_runner.tg.
//
//	go run . <helper.exe> <cases.txt>
package main

import (
	"bytes"
	"context"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

func unhex(h string) []byte {
	if h == "~" {
		return nil
	}
	b, err := hex.DecodeString(h)
	if err != nil {
		panic(err)
	}
	return b
}

func fnv(b []byte) uint32 {
	h := uint32(2166136261)
	for _, x := range b {
		h = (h ^ uint32(x)) * 16777619
	}
	return h
}

func esc(b []byte) string {
	var sb strings.Builder
	sb.WriteByte('"')
	for _, x := range b {
		switch {
		case x == '"':
			sb.WriteString("\\\"")
		case x == '\\':
			sb.WriteString("\\\\")
		case x == '\n':
			sb.WriteString("\\n")
		case x == '\r':
			sb.WriteString("\\r")
		case x >= 32 && x < 127:
			sb.WriteByte(x)
		default:
			sb.WriteString(fmt.Sprintf("\\x%02x", x))
		}
	}
	sb.WriteByte('"')
	return sb.String()
}

func summary(b []byte) string {
	if len(b) <= 4000 {
		return esc(b)
	}
	return fmt.Sprintf("len=%d fnv=%08x", len(b), fnv(b))
}

func main() {
	if len(os.Args) >= 2 && os.Args[1] == "vectors" {
		vectors()
		return
	}
	if len(os.Args) >= 3 && os.Args[1] == "lookup" {
		lookup(os.Args[2])
		return
	}
	helper := os.Args[1]
	data, err := os.ReadFile(os.Args[2])
	if err != nil {
		panic(err)
	}
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		words := strings.Split(line, " ")
		name, mode := words[0], words[1]
		prog := helper
		var args []string
		if mode == "BATCH" {
			fmt.Printf("%s: SKIP\n", name)
			continue
		}
		if mode == "NOPROGRAM" {
			prog = "dmv-no-such-program"
		} else {
			args = append(args, mode)
		}
		env := os.Environ()
		setEnv := false
		clear := false
		dir := ""
		var stdin []byte
		timeout := time.Duration(0)
		i := 2
		for i < len(words) && words[i] != "--" {
			o := words[i]
			switch {
			case strings.HasPrefix(o, "env:set:"):
				rest := strings.SplitN(o[8:], ":", 2)
				env = removeEnv(env, rest[0])
				env = append(env, rest[0]+"="+string(unhex(rest[1])))
				setEnv = true
			case strings.HasPrefix(o, "env:rm:"):
				env = removeEnv(env, o[7:])
				setEnv = true
			case o == "env:clear":
				env = nil
				clear = true
				setEnv = true
			case strings.HasPrefix(o, "cwd:"):
				dir = string(unhex(o[4:]))
			case strings.HasPrefix(o, "stdin:"):
				stdin = unhex(o[6:])
			case strings.HasPrefix(o, "timeout:"):
				ms, _ := strconv.Atoi(o[8:])
				timeout = time.Duration(ms) * time.Millisecond
			}
			i++
		}
		i++
		for ; i < len(words); i++ {
			args = append(args, string(unhex(words[i])))
		}
		if clear {
			// Go adds SYSTEMROOT to a cleared environment; Rust and Tigr do not.
			fmt.Printf("%s: SKIP\n", name)
			continue
		}
		ctx := context.Background()
		cancel := func() {}
		if timeout > 0 {
			ctx, cancel = context.WithTimeout(ctx, timeout)
		}
		cmd := exec.CommandContext(ctx, prog, args...)
		if setEnv {
			cmd.Env = env
		}
		cmd.Dir = dir
		if stdin != nil {
			cmd.Stdin = bytes.NewReader(stdin)
		}
		var so, se bytes.Buffer
		cmd.Stdout = &so
		cmd.Stderr = &se
		err := cmd.Run()
		timedOut := ctx.Err() != nil
		cancel()
		switch {
		case timedOut:
			fmt.Printf("%s: TIMEOUT\n", name)
		case cmd.ProcessState == nil:
			fmt.Printf("%s: START-ERROR\n", name)
		default:
			fmt.Printf("%s: exit=%d out=%s err=%s\n", name, uint32(cmd.ProcessState.ExitCode()), summary(so.Bytes()), summary(se.Bytes()))
		}
		_ = err
	}
}

func removeEnv(env []string, name string) []string {
	var out []string
	for _, e := range env {
		k := e
		if j := strings.Index(e[1:], "="); j >= 0 {
			k = e[:j+1]
		}
		if !strings.EqualFold(k, name) {
			out = append(out, e)
		}
	}
	return out
}

// vectors prints EscapeArg of every string up to length 4 over a small alphabet,
// as "<hex input>|<hex output>" (an empty input is "~").
func vectors() {
	alphabet := []string{"a", " ", "\t", "\"", "\\"}
	var all []string
	all = append(all, "")
	prev := []string{""}
	for n := 1; n <= 4; n++ {
		var next []string
		for _, p := range prev {
			for _, c := range alphabet {
				next = append(next, p+c)
			}
		}
		all = append(all, next...)
		prev = next
	}
	extra := []string{"h\u00e9llo w\u00f6rld", "\u4e2d\u6587", "a\"b c\\\"d \\\\", "C:\\Program Files\\x y\\", "x\\\\\\\"\\\\", "tab\tin\\"}
	all = append(all, extra...)
	for _, s := range all {
		in := "~"
		if s != "" {
			in = hex.EncodeToString([]byte(s))
		}
		fmt.Printf("%s|%s\n", in, hex.EncodeToString([]byte(syscall.EscapeArg(s))))
	}
	// filepath.Clean and Join on Windows
	paths := []string{"", ".", "..", "a", "a/b", "a\\b\\", "a\\.\\b", "a\\..\\b", "..\\a", "a\\..\\..\\b", "C:", "C:\\", "C:\\a\\..", "C:\\..\\a", "C:a", "C:a\\..", "\\\\host\\share\\x\\..\\y", "\\\\host\\share", "//host/share/a", "\\a\\b", "\\\\", "a\\\\b", "a//b", "./a", ".\\.\\a\\.", "C:\\a\\b\\..\\..\\..\\c", "x.\\y", "a b\\c d\\..\\e"}
	for _, p := range paths {
		fmt.Printf("clean|%s|%s\n", hex.EncodeToString([]byte(p)), hex.EncodeToString([]byte(filepath.Clean(p))))
	}
	pairs := [][2]string{{".", "foo.exe"}, {"", "foo"}, {"C:\\bin", "tool"}, {"C:\\bin\\", "tool"}, {"bin", "tool.exe"}, {"..", "x"}, {"a\\b", "..\\c"}, {"", ""}}
	for _, pr := range pairs {
		fmt.Printf("join|%s|%s|%s\n", hex.EncodeToString([]byte(pr[0])), hex.EncodeToString([]byte(pr[1])), hex.EncodeToString([]byte(filepath.Join(pr[0], pr[1]))))
	}
	lists := []string{"", "a;b", "a;;b", ";a;", "\"a;b\";c", "a\"b;c\"d;e", "C:\\x y;C:\\z"}
	for _, l := range lists {
		fmt.Printf("list|%s|%s\n", hex.EncodeToString([]byte(l)), splitHex(filepath.SplitList(l)))
	}
}

func splitHex(l []string) string {
	var parts []string
	for _, s := range l {
		parts = append(parts, "["+hex.EncodeToString([]byte(s))+"]")
	}
	return strings.Join(parts, "")
}

// lookup prints what exec.LookPath finds for a list of names, run in the
// fixture directory given (made by tests/run_tests.ps1): the working
// directory and PATH point into it. Paths are shown relative to it.
func lookup(dir string) {
	names := []string{"tool1", "tool2", "noext", "dup", "tool3", "dir", "UPPER", "weird.bat", "cwdtool", "both", "tool1.exe", "tool1.EXE", ".\\tool1", "bin1\\tool1", "bin1\\noext", "nonesuch", "tool1.com", "tool2.cmd", "weird.bat.exe", "dir.exe", "bin2\\dir", "samedir"}
	names = append(names, dir+"\\bin1\\tool1", dir+"\\bin2\\tool3", dir+"\\bin2\\dir", dir+"\\nonesuch", dir+"\\cwdtool")
	for _, n := range names {
		p, err := exec.LookPath(n)
		shown := strings.ReplaceAll(strings.TrimPrefix(strings.ToLower(p), strings.ToLower(dir)+"\\"), "\\", "/")
		label := strings.ReplaceAll(strings.TrimPrefix(n, dir+"\\"), "\\", "/")
		switch {
		case err == nil:
			fmt.Printf("%s => %s\n", label, shown)
		case errors.Is(err, exec.ErrDot):
			fmt.Printf("%s => DOT %s\n", label, shown)
		default:
			fmt.Printf("%s => NOTFOUND\n", label)
		}
	}
}
