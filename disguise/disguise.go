// Package main makes bridges look like something else (obfs4, webtunnel, snowflake, meek) right inside the app: iOS lets no
// app start other programs. It is lyrebird of the Tor Project without the part that talks to the program that started it.
package main

// #include <stdlib.h>
import "C"

import (
	"context"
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
	var serving sync.WaitGroup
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
		serving.Go(func() { serve(on, f, door) })
		at = append(at, name+" "+door.Addr().String())
	}
	lock.Lock()
	defer lock.Unlock()
	last++
	doors[last] = func() {
		end()
		serving.Wait()
	}
	return last, at
}

// shut returns when nobody is let in any more.
func shut(number int64) {
	lock.Lock()
	end := doors[number]
	delete(doors, number)
	lock.Unlock()
	if end != nil {
		end()
	}
}

// serve keeps one door open until the end. The phone may take it away from a program that sleeps: then it is opened anew, at the
// same place.
func serve(on context.Context, f base.ClientFactory, door net.Listener) {
	at := door.Addr().String()
	for {
		accept(on, f, door)
		for next := net.Listener(nil); next == nil; door = next {
			// Too many files may be open: not as fast as the processor can.
			select {
			case <-on.Done():
				return
			case <-time.After(time.Second):
			}
			next, _ = net.Listen("tcp", at)
		}
	}
}

func accept(on context.Context, f base.ClientFactory, door net.Listener) {
	defer context.AfterFunc(on, func() { _ = door.Close() })()
	defer door.Close()
	for {
		conn, err := door.Accept()
		if err != nil {
			return
		}
		go carry(on, f, conn)
	}
}

// dialled stops waiting for the end once it is closed: one exchange may dial many times.
type dialled struct {
	net.Conn
	forget func() bool
}

func (d dialled) Close() error {
	d.forget()
	return d.Conn.Close()
}

func carry(on context.Context, f base.ClientFactory, near net.Conn) {
	defer near.Close()
	on, end := context.WithCancel(on)
	defer end()
	context.AfterFunc(on, func() { _ = near.Close() })
	// A bridge may be silent for minutes, and a closed door must not go on asking it.
	dial := func(network, address string) (net.Conn, error) {
		conn, err := new(net.Dialer).DialContext(on, network, address)
		if err != nil {
			return nil, err
		}
		return dialled{conn, context.AfterFunc(on, func() { _ = conn.Close() })}, nil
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
