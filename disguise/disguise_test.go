package main

import (
	"io"
	"net"
	"strings"
	"testing"
	"time"

	"gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/goptlib"
	"gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird/transports"
	"golang.org/x/net/proxy"
)

// A bridge that repeats what it hears, reached the way arti does it: by SOCKS5, with the arguments in the place of the name.
func TestABridgeIsReachedThroughTheDoorUntilItIsClosed(t *testing.T) {
	number, at := open([]string{"obfs4", "unheard", "webtunnel", "snowflake", "meek_lite"})
	if len(at) != 4 || !strings.HasPrefix(at[0], "obfs4 127.0.0.1:") {
		t.Fatal(at)
	}
	server, err := transports.Get("obfs4").ServerFactory(t.TempDir(), &pt.Args{})
	if err != nil {
		t.Fatal(err)
	}
	bridge, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer bridge.Close()
	go func() {
		conn, err := bridge.Accept()
		if err != nil {
			return
		}
		if plain, err := server.WrapConn(conn); err == nil {
			_, _ = io.Copy(plain, plain)
		}
	}()
	cert, _ := server.Args().Get("cert")
	door := strings.TrimPrefix(at[0], "obfs4 ")
	// Longer than one field of SOCKS5 takes, so it goes on in the second.
	args := "cert=" + cert + ";iat-mode=0"
	arti, err := proxy.SOCKS5("tcp", door, &proxy.Auth{User: args, Password: "\x00"}, proxy.Direct)
	if err != nil {
		t.Fatal(err)
	}
	conn, err := arti.Dial("tcp", bridge.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	said := strings.Repeat("hello ", 10_000)
	go func() { _, _ = io.WriteString(conn, said) }()
	heard := make([]byte, len(said))
	if _, err := io.ReadFull(conn, heard); err != nil || string(heard) != said {
		t.Fatal(err)
	}
	shut(number)
	if again, err := net.Dial("tcp", door); err == nil {
		again.Close()
		t.Fatal("the door is still open")
	}
}

// A bridge that takes the call and says nothing: the closed door does not wait for it.
func TestASilentBridgeIsLeftWithTheDoor(t *testing.T) {
	number, at := open([]string{"obfs4"})
	bridge, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer bridge.Close()
	args := "cert=" + strings.Repeat("A", 70) + ";iat-mode=0"
	arti, err := proxy.SOCKS5("tcp", strings.TrimPrefix(at[0], "obfs4 "), &proxy.Auth{User: args, Password: "\x00"}, proxy.Direct)
	if err != nil {
		t.Fatal(err)
	}
	over := make(chan error, 1)
	go func() {
		_, err := arti.Dial("tcp", bridge.Addr().String())
		over <- err
	}()
	conn, err := bridge.Accept()
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	shut(number)
	_ = conn.SetReadDeadline(time.Now().Add(10 * time.Second))
	if _, err := io.Copy(io.Discard, conn); err != nil {
		t.Fatal("the call goes on: ", err)
	}
	if err := <-over; err == nil {
		t.Fatal("a silent bridge has answered")
	}
}
