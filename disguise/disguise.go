// Package main makes bridges look like something else (obfs4, webtunnel, snowflake, meek) right inside the app: iOS lets no
// app start other programs. It is lyrebird of the Tor Project without the part that talks to the program that started it.
package main

// #include <stdlib.h>
import "C"

import (
	"context"
	"errors"
	"io"
	golog "log"
	"net"
	"strings"
	"sync"
	"time"

	"gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird/common/socks5"
	"gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird/transports"
	"gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird/transports/base"
)

var (
	ready sync.Once
	lock  sync.Mutex
	last  int64
	doors = map[int64]func(){}
)

// Opens a door on this phone for each of the named disguises. Returns the number to close them by, and a line `obfs4
// 127.0.0.1:4321` for each that has opened. The text is freed by `free`.
//
//export disguise_open
func disguise_open(names *C.char, number *C.longlong) *C.char {
	n, at := open(strings.Fields(C.GoString(names)))
	*number = C.longlong(n)
	return C.CString(strings.Join(at, "\n"))
}

// Closes the doors and everything that goes through them or still tries to.
//
//export disguise_close
func disguise_close(number C.longlong) { shut(int64(number)) }

func open(names []string) (int64, []string) {
	ready.Do(func() {
		// Addresses must not get into the log of the phone.
		golog.SetOutput(io.Discard)
		_ = transports.Init()
	})
	on, end := context.WithCancel(context.Background())
	var at []string
	var all []net.Listener
	for _, name := range names {
		t := transports.Get(name)
		if t == nil {
			continue
		}
		f, err := t.ClientFactory("")
		if err != nil {
			continue
		}
		// A few of them call it without asking whether it is there.
		f.OnEvent(func(base.TransportEvent) {})
		door, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			continue
		}
		all = append(all, door)
		go accept(on, f, door)
		at = append(at, name+" "+door.Addr().String())
	}
	lock.Lock()
	defer lock.Unlock()
	last++
	doors[last] = func() {
		end()
		for _, door := range all {
			_ = door.Close()
		}
	}
	return last, at
}

func shut(number int64) {
	lock.Lock()
	defer lock.Unlock()
	if end := doors[number]; end != nil {
		end()
	}
	delete(doors, number)
}

func accept(on context.Context, f base.ClientFactory, door net.Listener) {
	for {
		conn, err := door.Accept()
		if errors.Is(err, net.ErrClosed) {
			return
		}
		if err != nil {
			// Too many files are open, or the phone has slept and taken the door away: not as fast as the processor can.
			time.Sleep(time.Second)
			continue
		}
		go carry(on, f, conn)
	}
}

func carry(on context.Context, f base.ClientFactory, near net.Conn) {
	defer near.Close()
	on, end := context.WithCancel(on)
	defer end()
	context.AfterFunc(on, func() { _ = near.Close() })
	// A bridge may be silent for minutes, and a closed door must not go on asking it.
	dial := func(network, address string) (net.Conn, error) {
		conn, err := new(net.Dialer).DialContext(on, network, address)
		if err == nil {
			context.AfterFunc(on, func() { _ = conn.Close() })
		}
		return conn, err
	}
	asked, err := socks5.Handshake(near)
	if err != nil {
		return
	}
	args, err := f.ParseArgs(&asked.Args)
	if err != nil {
		_ = asked.Reply(socks5.ReplyGeneralFailure)
		return
	}
	far, err := f.Dial("tcp", asked.Target, dial, args)
	if err != nil {
		_ = asked.Reply(socks5.ErrorToReplyCode(err))
		return
	}
	defer far.Close()
	if asked.Reply(socks5.ReplySucceeded) != nil {
		return
	}
	// The end of one way ends both.
	over := make(chan struct{}, 2)
	pass := func(to, from net.Conn) {
		_, _ = io.Copy(to, from)
		over <- struct{}{}
	}
	go pass(far, near)
	go pass(near, far)
	<-over
}

func main() {}
