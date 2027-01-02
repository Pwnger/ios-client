// Package meeklite holds the one file that takes the place of transport.go in the package of lyrebird with that name, which
// is under the GPL: the App Store cannot give that out. It asks the front of meek with the greeting of a browser.
package meeklite

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"net"
	"net/http"
	"time"

	utls "github.com/refraction-networking/utls"
	"gitlab.torproject.org/tpo/anti-censorship/pluggable-transports/lyrebird/transports/base"
	"golang.org/x/net/http2"
)

// Those of the system, unless a test has its own.
var roots *x509.CertPool

// roundTripper serves one connection of meek: it asks one question after another, all of one host.
type roundTripper struct {
	dial  base.DialFunc
	hello *utls.ClientHelloID
	inner http.RoundTripper
}

func newRoundTripper(dial base.DialFunc, hello *utls.ClientHelloID) http.RoundTripper {
	return &roundTripper{dial: dial, hello: hello}
}

// RoundTrip finds out with the first question which protocol the front speaks.
func (t *roundTripper) RoundTrip(r *http.Request) (*http.Response, error) {
	if t.inner == nil {
		if err := t.begin(r); err != nil {
			if r.Body != nil {
				r.Body.Close()
			}
			return nil, err
		}
	}
	return t.inner.RoundTrip(r)
}

func (t *roundTripper) begin(r *http.Request) error {
	if r.URL.Scheme != "https" {
		t.inner = &http.Transport{DialContext: func(_ context.Context, network, at string) (net.Conn, error) {
			return t.dial(network, at)
		}}
		return nil
	}
	at := r.URL.Host
	if r.URL.Port() == "" {
		at = net.JoinHostPort(r.URL.Hostname(), "443")
	}
	first, err := t.greet("tcp", at)
	if err != nil {
		return err
	}
	second := func(conn *utls.UConn) bool { return conn.ConnectionState().NegotiatedProtocol == http2.NextProtoTLS }
	speaks := second(first)
	ready := make(chan net.Conn, 1)
	ready <- first
	dial := func(_ context.Context, network, at string) (net.Conn, error) {
		select {
		case conn := <-ready:
			return conn, nil
		default:
		}
		conn, err := t.greet(network, at)
		if err == nil && second(conn) != speaks {
			conn.Close()
			return nil, errors.New("the front speaks another protocol now")
		}
		if err != nil {
			return nil, err
		}
		return conn, nil
	}
	if speaks {
		t.inner = &http2.Transport{DialTLSContext: func(ctx context.Context, network, at string, _ *tls.Config) (net.Conn, error) {
			return dial(ctx, network, at)
		}}
	} else {
		t.inner = &http.Transport{DialTLSContext: dial}
	}
	return nil
}

func (t *roundTripper) greet(network, at string) (*utls.UConn, error) {
	host, _, err := net.SplitHostPort(at)
	if err != nil {
		return nil, err
	}
	raw, err := t.dial(network, at)
	if err != nil {
		return nil, err
	}
	// Small records at the beginning are a habit of Go and not of browsers.
	conn := utls.UClient(raw, &utls.Config{ServerName: host, RootCAs: roots, DynamicRecordSizingDisabled: true}, *t.hello)
	err = raw.SetDeadline(time.Now().Add(30 * time.Second))
	if err == nil {
		err = conn.Handshake()
	}
	if err == nil {
		err = raw.SetDeadline(time.Time{})
	}
	if err != nil {
		raw.Close()
		return nil, err
	}
	return conn, nil
}
