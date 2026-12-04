package core

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"crypto/tls"
	"encoding/hex"
	"fmt"
	"html"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"strings"
	"sync"
)

// Proxy local para WebViews: a WebView não usa o tsnet, então ela acessa
// http://127.0.0.1:<porta> e o proxy repassa pela tailnet.
//
// Segurança: escuta só em 127.0.0.1, porta aleatória, e exige um token
// aleatório (vira cookie HttpOnly na primeira carga). Outros apps do
// aparelho não conseguem usar o proxy sem o token.

type webProxy struct {
	ln  net.Listener
	srv *http.Server
}

var (
	proxyMu sync.Mutex
	proxies = map[string]*webProxy{} // chave: URL local base
)

// StartWebProxy cria um proxy para target (ex.: "https://clei-server:9443").
// insecureTLS aceita certificado autoassinado (o tráfego já vai cifrado pelo WireGuard).
// Devolve a URL que a WebView deve abrir (já com o token).
func StartWebProxy(target string, insecureTLS bool) (string, error) {
	s, err := server()
	if err != nil {
		return "", err
	}
	tu, err := url.Parse(target)
	if err != nil || tu.Host == "" {
		return "", fmt.Errorf("target inválido: %q", target)
	}
	tok := make([]byte, 24)
	rand.Read(tok)
	token := hex.EncodeToString(tok)

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return "", err
	}
	port := ln.Addr().(*net.TCPAddr).Port
	local := fmt.Sprintf("http://127.0.0.1:%d", port)
	cookieName := fmt.Sprintf("clei_proxy_%d", port)

	rp := httputil.NewSingleHostReverseProxy(tu)
	baseDirector := rp.Director
	rp.Director = func(r *http.Request) {
		baseDirector(r)
		r.Host = tu.Host
		// Troca o Cookie pelos cookies do serviço (sem o token do proxy).
		r.Header.Del("Cookie")
		if orig := r.Context().Value(cookieKey{}); orig != nil {
			if v := orig.(string); v != "" {
				r.Header.Set("Cookie", v)
			}
		}
		if o := r.Header.Get("Origin"); o != "" {
			r.Header.Set("Origin", tu.Scheme+"://"+tu.Host)
		}
		if ref := r.Header.Get("Referer"); ref != "" {
			r.Header.Set("Referer", strings.Replace(ref, local, tu.Scheme+"://"+tu.Host, 1))
		}
	}
	rp.Transport = &http.Transport{
		DialContext:     s.Dial,
		TLSClientConfig: &tls.Config{InsecureSkipVerify: insecureTLS},
		ForceAttemptHTTP2: false,
	}
	rp.ErrorHandler = func(w http.ResponseWriter, r *http.Request, err error) {
		plat.Log(fmt.Sprintf("proxy %s %s: %v", target, r.URL.Path, err))
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.WriteHeader(http.StatusBadGateway)
		fmt.Fprintf(w, `<html><body style="background:#0E1116;color:#E6EDF3;font-family:sans-serif;padding:24px">
<h2>Não foi possível acessar o serviço</h2><p><b>%s</b></p><p style="color:#F87171">%s</p></body></html>`,
			html.EscapeString(target), html.EscapeString(err.Error()))
	}
	rp.ModifyResponse = func(resp *http.Response) error {
		// Redirecionamentos absolutos para o serviço voltam para o proxy.
		if loc := resp.Header.Get("Location"); loc != "" {
			if lu, err := url.Parse(loc); err == nil && lu.Host == tu.Host {
				lu.Scheme, lu.Host = "http", ln.Addr().String()
				resp.Header.Set("Location", lu.String())
			}
		}
		// Cookies "Secure" funcionam em 127.0.0.1 (contexto confiável), mas
		// removemos Domain para o cookie ficar no host local.
		if sc := resp.Header.Values("Set-Cookie"); len(sc) > 0 {
			resp.Header.Del("Set-Cookie")
			for _, c := range sc {
				resp.Header.Add("Set-Cookie", stripCookieDomain(c))
			}
		}
		return nil
	}

	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if q := r.URL.Query().Get("_clei"); q != "" {
			if subtle.ConstantTimeCompare([]byte(q), []byte(token)) != 1 {
				http.Error(w, "forbidden", http.StatusForbidden)
				return
			}
			http.SetCookie(w, &http.Cookie{Name: cookieName, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode})
			qs := r.URL.Query()
			qs.Del("_clei")
			r.URL.RawQuery = qs.Encode()
			http.Redirect(w, r, r.URL.RequestURI(), http.StatusFound)
			return
		}
		c, err := r.Cookie(cookieName)
		if err != nil || subtle.ConstantTimeCompare([]byte(c.Value), []byte(token)) != 1 {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		// Repassa os demais cookies (do serviço), sem o do proxy.
		var keep []string
		for _, ck := range r.Cookies() {
			if !strings.HasPrefix(ck.Name, "clei_proxy_") {
				keep = append(keep, ck.Name+"="+ck.Value)
			}
		}
		r = r.WithContext(context.WithValue(r.Context(), cookieKey{}, strings.Join(keep, "; ")))
		rp.ServeHTTP(w, r)
	})

	hs := &http.Server{Handler: h}
	go hs.Serve(ln)

	proxyMu.Lock()
	proxies[local] = &webProxy{ln: ln, srv: hs}
	proxyMu.Unlock()
	return local + "/?_clei=" + token, nil
}

type cookieKey struct{}

func stripCookieDomain(c string) string {
	parts := strings.Split(c, ";")
	out := parts[:0]
	for _, p := range parts {
		if strings.HasPrefix(strings.ToLower(strings.TrimSpace(p)), "domain=") {
			continue
		}
		out = append(out, p)
	}
	return strings.Join(out, ";")
}

// StopWebProxy encerra o proxy (passe a URL devolvida por StartWebProxy).
func StopWebProxy(proxyURL string) {
	u, err := url.Parse(proxyURL)
	if err != nil {
		return
	}
	key := u.Scheme + "://" + u.Host
	proxyMu.Lock()
	p := proxies[key]
	delete(proxies, key)
	proxyMu.Unlock()
	if p != nil {
		p.srv.Close()
	}
}

func stopAllProxies() {
	proxyMu.Lock()
	all := proxies
	proxies = map[string]*webProxy{}
	proxyMu.Unlock()
	for _, p := range all {
		p.srv.Close()
	}
}
