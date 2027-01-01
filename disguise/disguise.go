// Package main makes bridges look like something else (obfs4, webtunnel, snowflake, meek) right inside the app: iOS lets no
// app start other programs. It is lyrebird of the Tor Project without the part that talks to the program that started it.
package main

// #include <stdlib.h>
import "C"

import (
	"errors"
	"io"
	golog "log"
	"net"
	"strings"
	"sync"

	"gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird/common/socks5"
	"gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird/transports"
	"gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird/transports/base"
	"golang.org/x/net/proxy"
)

var (
	ready sync.Once
	lock  sync.Mutex
	last  int64
	doors = map[int64][]net.Listener{}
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

// Closes the doors, and what goes through them ends by itself.
//
//export disguise_close
func disguise_close(number C.longlong) { shut(int64(number)) }

func open(names []string) (int64, []string) {
	ready.Do(func() {
		// Addresses must not get into the log of the phone.
		golog.SetOutput(io.Discard)
		_ = transports.Init()
	})
	var mine []net.Listener
	var at []string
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
		go accept(f, door)
		mine = append(mine, door)
		at = append(at, name+" "+door.Addr().String())
	}
	lock.Lock()
	defer lock.Unlock()
	last++
	doors[last] = mine
	return last, at
}

func shut(number int64) {
	lock.Lock()
	defer lock.Unlock()
	for _, door := range doors[number] {
		_ = door.Close()
	}
	delete(doors, number)
}

func accept(f base.ClientFactory, door net.Listener) {
	for {
		conn, err := door.Accept()
		if errors.Is(err, net.ErrClosed) {
			return
		}
		if err == nil {
			go carry(f, conn)
		}
	}
}

func carry(f base.ClientFactory, near net.Conn) {
	defer near.Close()
	asked, err := socks5.Handshake(near)
	if err != nil {
		return
	}
	args, err := f.ParseArgs(&asked.Args)
	if err != nil {
		_ = asked.Reply(socks5.ReplyGeneralFailure)
		return
	}
	far, err := f.Dial("tcp", asked.Target, proxy.Direct.Dial, args)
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
