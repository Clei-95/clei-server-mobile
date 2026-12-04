package core

import (
	"fmt"
	"io"
	"net/http"
	"time"
)

// HTTPGet faz um GET pela tailnet (ex.: alertas do ntfy no servidor) e devolve o corpo.
func HTTPGet(url string, timeoutSec int) (string, error) {
	c := &http.Client{
		Timeout:   time.Duration(timeoutSec) * time.Second,
		Transport: &http.Transport{DialContext: dial},
	}
	resp, err := c.Get(url)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 2<<20))
	if err != nil {
		return "", err
	}
	if resp.StatusCode >= 400 {
		return "", fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	return string(b), nil
}

// IsRunning diz se a tailnet já está conectada (para o trabalho em segundo plano).
func IsRunning() bool {
	mu.Lock()
	defer mu.Unlock()
	return srv != nil && status.State == "Running"
}
