// bench: the three numbers of tests/linux/test_adapter.tg for Go's os/exec (for the README table)
package main

import (
	"bytes"
	"fmt"
	"os/exec"
	"time"
)

func main() {
	t0 := time.Now()
	for i := 0; i < 200; i++ {
		_ = exec.Command("/bin/true").Run()
	}
	fmt.Printf("go os/exec: spawn + wait of /bin/true: %d us each\n", time.Since(t0).Microseconds()/200)
	t1 := time.Now()
	var out bytes.Buffer
	c := exec.Command("/bin/sh", "-c", "head -c 20000000 /dev/zero")
	c.Stdout = &out
	_ = c.Run()
	fmt.Printf("go os/exec: 20 MB captured: %d ms (%d bytes)\n", time.Since(t1).Milliseconds(), out.Len())
	t2 := time.Now()
	c2 := exec.Command("/bin/sh", "-c", "head -c 100000000 /dev/zero")
	_ = c2.Run()
	fmt.Printf("go os/exec: 100 MB discarded (stdout nil): %d ms\n", time.Since(t2).Milliseconds())
}
