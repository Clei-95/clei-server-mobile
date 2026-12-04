package core

import (
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"golang.org/x/crypto/ssh"
)

// API do Docker Engine acessada pelo túnel SSH da sessão SFTP:
// abre /var/run/docker.sock no servidor (direct-streamlocal) e, se o sshd
// não permitir, usa "docker system dial-stdio" como ponte.

const dockerSock = "/var/run/docker.sock"

var (
	dockerMu      sync.Mutex
	dockerClients = map[int]*http.Client{}
)

func sshClientFor(id int) (*ssh.Client, error) {
	sftpMu.Lock()
	s := sftps[id]
	sftpMu.Unlock()
	if s == nil {
		return nil, errors.New("sessão SFTP não encontrada")
	}
	return s.conn.client, nil
}

// stdioConn transforma uma sessão SSH (stdin/stdout) numa net.Conn.
type stdioConn struct {
	sess *ssh.Session
	r    io.Reader
	w    io.WriteCloser
}

func (c *stdioConn) Read(b []byte) (int, error)  { return c.r.Read(b) }
func (c *stdioConn) Write(b []byte) (int, error) { return c.w.Write(b) }
func (c *stdioConn) Close() error {
	c.w.Close()
	return c.sess.Close()
}
func (c *stdioConn) LocalAddr() net.Addr              { return dummyAddr{} }
func (c *stdioConn) RemoteAddr() net.Addr             { return dummyAddr{} }
func (c *stdioConn) SetDeadline(time.Time) error      { return nil }
func (c *stdioConn) SetReadDeadline(time.Time) error  { return nil }
func (c *stdioConn) SetWriteDeadline(time.Time) error { return nil }

type dummyAddr struct{}

func (dummyAddr) Network() string { return "ssh" }
func (dummyAddr) String() string  { return "docker" }

func dialDocker(sc *ssh.Client) (net.Conn, error) {
	if c, err := sc.Dial("unix", dockerSock); err == nil {
		return c, nil
	}
	sess, err := sc.NewSession()
	if err != nil {
		return nil, err
	}
	w, err := sess.StdinPipe()
	if err != nil {
		sess.Close()
		return nil, err
	}
	r, err := sess.StdoutPipe()
	if err != nil {
		sess.Close()
		return nil, err
	}
	if err := sess.Start("docker system dial-stdio"); err != nil {
		sess.Close()
		return nil, fmt.Errorf("não foi possível acessar o Docker: %w", err)
	}
	return &stdioConn{sess: sess, r: r, w: w}, nil
}

func dockerHTTP(id int) (*http.Client, error) {
	sc, err := sshClientFor(id)
	if err != nil {
		return nil, err
	}
	dockerMu.Lock()
	defer dockerMu.Unlock()
	if c := dockerClients[id]; c != nil {
		return c, nil
	}
	c := &http.Client{
		Timeout: 60 * time.Second,
		Transport: &http.Transport{
			DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
				return dialDocker(sc)
			},
			MaxIdleConns:    4,
			IdleConnTimeout: 30 * time.Second,
		},
	}
	dockerClients[id] = c
	return c, nil
}

func dockerForget(id int) {
	dockerMu.Lock()
	c := dockerClients[id]
	delete(dockerClients, id)
	dockerMu.Unlock()
	if c != nil {
		c.CloseIdleConnections()
	}
}

func dockerDo(id int, method, path, body string) (int, []byte, error) {
	c, err := dockerHTTP(id)
	if err != nil {
		return 0, nil, err
	}
	var rd io.Reader
	if body != "" {
		rd = strings.NewReader(body)
	}
	req, err := http.NewRequest(method, "http://docker"+path, rd)
	if err != nil {
		return 0, nil, err
	}
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := c.Do(req)
	if err != nil {
		if strings.Contains(err.Error(), "permission denied") {
			return 0, nil, errors.New("sem permissão no Docker: adicione o usuário ao grupo docker")
		}
		return 0, nil, err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 16<<20))
	return resp.StatusCode, b, err
}

// DockerRequest faz uma chamada à API do Docker. Devolve JSON {status, body}.
func DockerRequest(id int, method, path, body string) (string, error) {
	st, b, err := dockerDo(id, method, path, body)
	if err != nil {
		return "", err
	}
	out, _ := json.Marshal(map[string]any{"status": st, "body": string(b)})
	return string(out), nil
}

// DockerLogs devolve as últimas linhas de log (stdout+stderr) já em texto.
// since = unix segundos (0 = desde o início), tail = 0 para todas.
func DockerLogs(id int, container string, tail int, since int64) (string, error) {
	q := url.Values{"stdout": {"1"}, "stderr": {"1"}, "timestamps": {"1"}}
	if tail > 0 {
		q.Set("tail", fmt.Sprint(tail))
	}
	if since > 0 {
		q.Set("since", fmt.Sprint(since))
	}
	st, b, err := dockerDo(id, "GET", "/containers/"+url.PathEscape(container)+"/logs?"+q.Encode(), "")
	if err != nil {
		return "", err
	}
	if st >= 300 {
		return "", fmt.Errorf("docker: %s", dockerMsg(b))
	}
	return demuxLogs(b), nil
}

// demuxLogs remove os cabeçalhos de 8 bytes dos logs de containers sem TTY.
func demuxLogs(b []byte) string {
	var sb strings.Builder
	i := 0
	for i+8 <= len(b) {
		if b[i] > 2 || b[i+1] != 0 || b[i+2] != 0 || b[i+3] != 0 {
			return string(b) // container com TTY: texto puro
		}
		n := int(binary.BigEndian.Uint32(b[i+4 : i+8]))
		if i+8+n > len(b) {
			break
		}
		sb.Write(b[i+8 : i+8+n])
		i += 8 + n
	}
	if i == 0 && len(b) > 0 {
		return string(b)
	}
	return sb.String()
}

func dockerMsg(b []byte) string {
	var m struct {
		Message string `json:"message"`
	}
	if json.Unmarshal(b, &m) == nil && m.Message != "" {
		return m.Message
	}
	return strings.TrimSpace(string(b))
}

type statsOut struct {
	CPU      float64 `json:"cpu"`      // % (100 = um núcleo inteiro)
	Mem      uint64  `json:"mem"`      // bytes
	MemLimit uint64  `json:"memLimit"` // bytes
	RX       uint64  `json:"rx"`
	TX       uint64  `json:"tx"`
}

// DockerStats lê CPU/memória/rede de vários containers (ids separados por vírgula),
// em paralelo. Devolve JSON {id: {cpu, mem, memLimit, rx, tx}}.
func DockerStats(id int, idsCSV string) (string, error) {
	ids := strings.Split(idsCSV, ",")
	res := map[string]statsOut{}
	var mu sync.Mutex
	var wg sync.WaitGroup
	sem := make(chan struct{}, 6)
	for _, cid := range ids {
		cid = strings.TrimSpace(cid)
		if cid == "" {
			continue
		}
		wg.Add(1)
		go func(cid string) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			st, b, err := dockerDo(id, "GET", "/containers/"+url.PathEscape(cid)+"/stats?stream=false", "")
			if err != nil || st >= 300 {
				return
			}
			var s struct {
				CPU struct {
					Usage struct {
						Total uint64 `json:"total_usage"`
					} `json:"cpu_usage"`
					System uint64 `json:"system_cpu_usage"`
					Online int    `json:"online_cpus"`
				} `json:"cpu_stats"`
				Pre struct {
					Usage struct {
						Total uint64 `json:"total_usage"`
					} `json:"cpu_usage"`
					System uint64 `json:"system_cpu_usage"`
				} `json:"precpu_stats"`
				Mem struct {
					Usage uint64            `json:"usage"`
					Limit uint64            `json:"limit"`
					Stats map[string]uint64 `json:"stats"`
				} `json:"memory_stats"`
				Networks map[string]struct {
					RX uint64 `json:"rx_bytes"`
					TX uint64 `json:"tx_bytes"`
				} `json:"networks"`
			}
			if json.Unmarshal(b, &s) != nil {
				return
			}
			o := statsOut{MemLimit: s.Mem.Limit}
			cd := float64(s.CPU.Usage.Total) - float64(s.Pre.Usage.Total)
			sd := float64(s.CPU.System) - float64(s.Pre.System)
			if cd > 0 && sd > 0 {
				n := s.CPU.Online
				if n == 0 {
					n = 1
				}
				o.CPU = cd / sd * float64(n) * 100
			}
			cache := s.Mem.Stats["inactive_file"]
			if v, ok := s.Mem.Stats["total_inactive_file"]; ok {
				cache = v
			}
			if s.Mem.Usage > cache {
				o.Mem = s.Mem.Usage - cache
			} else {
				o.Mem = s.Mem.Usage
			}
			for _, n := range s.Networks {
				o.RX += n.RX
				o.TX += n.TX
			}
			mu.Lock()
			res[cid] = o
			mu.Unlock()
		}(cid)
	}
	wg.Wait()
	b, _ := json.Marshal(res)
	return string(b), nil
}
