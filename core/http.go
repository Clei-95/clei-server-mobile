package core

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

type httpResult struct {
	Status  int               `json:"status"`
	Headers map[string]string `json:"headers"`
	Body    string            `json:"body"`
}

// HTTPRequest faz uma requisição pela tailnet (para APIs dos seus serviços,
// ex.: API do Portainer). headersJSON: {"X-API-Key":"..."}.
// Devolve JSON {"status":200,"headers":{..},"body":"..."}.
func HTTPRequest(method, url, headersJSON, body string, insecureTLS bool) (string, error) {
	s, err := server()
	if err != nil {
		return "", err
	}
	client := &http.Client{
		Timeout: 30 * time.Second,
		Transport: &http.Transport{
			DialContext:     s.Dial,
			TLSClientConfig: &tls.Config{InsecureSkipVerify: insecureTLS},
		},
	}
	var rb io.Reader
	if body != "" {
		rb = strings.NewReader(body)
	}
	req, err := http.NewRequest(method, url, rb)
	if err != nil {
		return "", err
	}
	if headersJSON != "" {
		var h map[string]string
		if err := json.Unmarshal([]byte(headersJSON), &h); err == nil {
			for k, v := range h {
				req.Header.Set(k, v)
			}
		}
	}
	resp, err := client.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 16<<20))
	if err != nil {
		return "", err
	}
	res := httpResult{Status: resp.StatusCode, Headers: map[string]string{}, Body: string(b)}
	for k := range resp.Header {
		res.Headers[k] = resp.Header.Get(k)
	}
	out, _ := json.Marshal(res)
	return string(out), nil
}

// Ping testa uma porta TCP pela tailnet e devolve a latência em ms (-1 = fora do ar).
func Ping(host string, port int) int {
	s, err := server()
	if err != nil {
		return -1
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	start := time.Now()
	c, err := s.Dial(ctx, "tcp", splitHostPort(host, port))
	if err != nil {
		plat.Log(fmt.Sprintf("ping %s:%d falhou: %v", host, port, err))
		return -1
	}
	c.Close()
	return int(time.Since(start).Milliseconds())
}
