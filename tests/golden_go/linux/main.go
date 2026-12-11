// Golden driver for tigr-process on Linux: runs tests/linux/cases.txt with Go's os/exec and
// prints one line per case in the format of tests/linux/golden_runner.tg.
//
//	GOOS=linux go build -o golden_go_linux ./linux
//	env -i PATH=/usr/bin:/bin DMV_PARENT="parent value" ./golden_go_linux tests/linux/cases.txt
//	./golden_go_linux lookup <fixture dir>
package main

import (
	"bytes"
	"context"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"os/exec"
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

func errnoOf(err error) int {
	var en syscall.Errno
	if errors.As(err, &en) {
		return int(en)
	}
	if errors.Is(err, exec.ErrNotFound) {
		return 2
	}
	if errors.Is(err, os.ErrPermission) {
		return 13
	}
	return -1
}

func main() {
	if len(os.Args) >= 3 && os.Args[1] == "lookup" {
		lookup(os.Args[2])
		return
	}
	data, err := os.ReadFile(os.Args[1])
	if err != nil {
		panic(err)
	}
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		words := strings.Split(line, " ")
		name, prog := words[0], words[1]
		env := os.Environ()
		setEnv := false
		dir := ""
		var stdin []byte
		hasStdin := false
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
				env = []string{}
				setEnv = true
			case strings.HasPrefix(o, "cwd:"):
				dir = string(unhex(o[4:]))
			case strings.HasPrefix(o, "stdin:"):
				stdin = unhex(o[6:])
				hasStdin = true
			case strings.HasPrefix(o, "stdinrep:"):
				rest := strings.SplitN(o[9:], ":", 2)
				n, _ := strconv.Atoi(rest[1])
				stdin = bytes.Repeat(unhex(rest[0]), n)
				hasStdin = true
			case strings.HasPrefix(o, "timeout:"):
				ms, _ := strconv.Atoi(o[8:])
				timeout = time.Duration(ms) * time.Millisecond
			}
			i++
		}
		i++
		var args []string
		for ; i < len(words); i++ {
			args = append(args, string(unhex(words[i])))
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
		if hasStdin && len(stdin) > 0 {
			cmd.Stdin = bytes.NewReader(stdin)
		}
		var so, se bytes.Buffer
		cmd.Stdout = &so
		cmd.Stderr = &se
		cmd.WaitDelay = 5 * time.Second
		err := cmd.Run()
		timedOut := ctx.Err() != nil
		cancel()
		switch {
		case timedOut:
			fmt.Printf("%s: TIMEOUT\n", name)
		case cmd.ProcessState == nil:
			fmt.Printf("%s: START-ERROR errno=%d\n", name, errnoOf(err))
		default:
			ws := cmd.ProcessState.Sys().(syscall.WaitStatus)
			if ws.Signaled() {
				fmt.Printf("%s: exit=-1 sig=%d out=%s err=%s\n", name, int(ws.Signal()), summary(so.Bytes()), summary(se.Bytes()))
			} else {
				fmt.Printf("%s: exit=%d sig=0 out=%s err=%s\n", name, cmd.ProcessState.ExitCode(), summary(so.Bytes()), summary(se.Bytes()))
			}
		}
	}
}

func removeEnv(env []string, name string) []string {
	var out []string
	for _, e := range env {
		k := e
		if j := strings.Index(e, "="); j >= 0 {
			k = e[:j]
		}
		if k != name {
			out = append(out, e)
		}
	}
	return out
}

// lookup prints what exec.LookPath finds for a list of names, with the working directory and PATH
// prepared by tests/linux/run_linux.ps1 (a fixture directory). Paths are shown relative to it.
func lookup(dir string) {
	names := []string{"tool1", "tool2", "noexec", "dup", "isdir", "link-to-tool1", "dangling", "cwdtool", "nonesuch", "bin1/tool1", "./tool1", "./cwdtool", "bin1/isdir", "../fixture/bin1/tool1", dir + "/bin1/tool1", dir + "/nonesuch", "bin1/", "UPPER", "upper", "a b", "bin2/tool1", "dup2"}
	for _, n := range names {
		p, err := exec.LookPath(n)
		shown := strings.TrimPrefix(p, dir+"/")
		label := strings.TrimPrefix(n, dir+"/")
		switch {
		case err == nil:
			fmt.Printf("%s => %s\n", label, shown)
		case errors.Is(err, exec.ErrDot):
			fmt.Printf("%s => DOT %s\n", label, shown)
		case errors.Is(err, os.ErrPermission):
			fmt.Printf("%s => PERMISSION\n", label)
		default:
			fmt.Printf("%s => NOTFOUND\n", label)
		}
	}
}
