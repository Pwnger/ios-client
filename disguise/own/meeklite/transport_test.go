package meeklite

import (
	"crypto/x509"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	utls "github.com/refraction-networking/utls"
)

func TestTheFrontIsAskedInItsOwnProtocol(t *testing.T) {
	for _, two := range []bool{true, false} {
		var calls int
		front := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			said, _ := io.ReadAll(r.Body)
			_, _ = io.WriteString(w, r.Proto+" "+r.Host+" "+string(said))
		}))
		front.EnableHTTP2 = two
		front.StartTLS()
		defer front.Close()
		roots = x509.NewCertPool()
		roots.AddCert(front.Certificate())
		dial := func(network, _ string) (net.Conn, error) {
			calls++
			return net.Dial(network, front.Listener.Addr().String())
		}
		trip := newRoundTripper(dial, &utls.HelloChrome_Auto)
		for _, said := range []string{"one", "two"} {
			r, _ := http.NewRequest("POST", "https://example.com/", strings.NewReader(said))
			r.Host = "hidden.example"
			answer, err := trip.RoundTrip(r)
			if err != nil {
				t.Fatal(err)
			}
			heard, _ := io.ReadAll(answer.Body)
			answer.Body.Close()
			if want := map[bool]string{true: "HTTP/2.0", false: "HTTP/1.1"}[two] + " hidden.example " + said; string(heard) != want {
				t.Errorf("%s instead of %s", heard, want)
			}
		}
		if calls != 1 {
			t.Errorf("%d connections", calls)
		}
		// A front that the system does not trust.
		roots = x509.NewCertPool()
		body := &watched{Reader: strings.NewReader("question")}
		r, _ := http.NewRequest("POST", "https://example.com/", body)
		if _, err := newRoundTripper(dial, &utls.HelloChrome_Auto).RoundTrip(r); err == nil {
			t.Error("anybody could be the front")
		}
		if !body.closed {
			t.Error("the question is still open")
		}
	}
}

type watched struct {
	io.Reader
	closed bool
}

func (w *watched) Close() error {
	w.closed = true
	return nil
}
