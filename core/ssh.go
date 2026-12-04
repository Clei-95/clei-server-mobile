package core

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"sync"
	"time"

	"golang.org/x/crypto/ssh"
)

// TerminalSink recebe a saída de uma sessão de terminal (implementado no Kotlin).
type TerminalSink interface {
	OnData(data []byte)
	OnClosed(reason string)
}

type sshConn struct {
	client      *ssh.Client
	fingerprint string
}

type termSession struct {
	conn    *sshConn
	session *ssh.Session
	stdin   io.WriteCloser
}

var (
	sessMu   sync.Mutex
	nextID   = 1
	terms    = map[int]*termSession{}
	lastFP   string
)

// dialSSH conecta via tailnet.
//   - privateKey: PEM (OpenSSH/PKCS8); vazio = não usa chave
//   - password: vazio = não usa senha
//   - knownFingerprint: SHA256 da chave do host já confiada; vazio = primeiro acesso (TOFU)
//
// Com Tailscale SSH ativo no servidor, deixe chave e senha vazias.
func dialSSH(host string, port int, user, privateKey, password, knownFingerprint string) (*sshConn, error) {
	s, err := server()
	if err != nil {
		return nil, err
	}
	var auth []ssh.AuthMethod
	if privateKey != "" {
		signer, err := ssh.ParsePrivateKey([]byte(privateKey))
		if err != nil {
			return nil, fmt.Errorf("chave privada inválida: %w", err)
		}
		auth = append(auth, ssh.PublicKeys(signer))
	}
	if password != "" {
		auth = append(auth, ssh.Password(password), ssh.KeyboardInteractive(
			func(_, _ string, qs []string, _ []bool) ([]string, error) {
				ans := make([]string, len(qs))
				for i := range ans {
					ans[i] = password
				}
				return ans, nil
			}))
	}
	var seenFP string
	cfg := &ssh.ClientConfig{
		User: user,
		Auth: auth,
		HostKeyCallback: func(_ string, _ net.Addr, key ssh.PublicKey) error {
			seenFP = ssh.FingerprintSHA256(key)
			if knownFingerprint != "" && knownFingerprint != seenFP {
				return fmt.Errorf("HOST_KEY_MISMATCH: a chave do servidor mudou (%s)", seenFP)
			}
			return nil
		},
		Timeout: 15 * time.Second,
	}
	addr := splitHostPort(host, port)
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	nc, err := s.Dial(ctx, "tcp", addr)
	if err != nil {
		return nil, err
	}
	c, chans, reqs, err := ssh.NewClientConn(nc, addr, cfg)
	if err != nil {
		nc.Close()
		return nil, err
	}
	sessMu.Lock()
	lastFP = seenFP
	sessMu.Unlock()
	return &sshConn{client: ssh.NewClient(c, chans, reqs), fingerprint: seenFP}, nil
}

// LastHostFingerprint devolve o fingerprint visto na última conexão
// (para salvar no primeiro acesso).
func LastHostFingerprint() string {
	sessMu.Lock()
	defer sessMu.Unlock()
	return lastFP
}

// SSHOpen abre um shell interativo (ou roda [command] num PTY, ex.: tmux)
// e devolve o id da sessão. O motivo do fechamento começa com "exit:" quando
// o shell terminou normalmente e "lost:" quando a conexão caiu.
func SSHOpen(host string, port int, user, privateKey, password, knownFingerprint, command string, cols, rows int, sink TerminalSink) (int, error) {
	if sink == nil {
		return 0, errors.New("sink nulo")
	}
	conn, err := dialSSH(host, port, user, privateKey, password, knownFingerprint)
	if err != nil {
		return 0, err
	}
	sess, err := conn.client.NewSession()
	if err != nil {
		conn.client.Close()
		return 0, err
	}
	modes := ssh.TerminalModes{ssh.ECHO: 1, ssh.TTY_OP_ISPEED: 115200, ssh.TTY_OP_OSPEED: 115200}
	if err := sess.RequestPty("xterm-256color", rows, cols, modes); err != nil {
		conn.client.Close()
		return 0, err
	}
	stdin, _ := sess.StdinPipe()
	stdout, _ := sess.StdoutPipe()
	stderr, _ := sess.StderrPipe()
	if command != "" {
		err = sess.Start(command)
	} else {
		err = sess.Shell()
	}
	if err != nil {
		conn.client.Close()
		return 0, err
	}
	stopKA := make(chan struct{})
	go keepAlive(conn.client, stopKA)

	sessMu.Lock()
	id := nextID
	nextID++
	terms[id] = &termSession{conn: conn, session: sess, stdin: stdin}
	sessMu.Unlock()

	pump := func(r io.Reader) {
		buf := make([]byte, 32*1024)
		for {
			n, err := r.Read(buf)
			if n > 0 {
				out := make([]byte, n)
				copy(out, buf[:n])
				sink.OnData(out)
			}
			if err != nil {
				return
			}
		}
	}
	go pump(stderr)
	go func() {
		pump(stdout)
		err := sess.Wait()
		close(stopKA)
		reason := "exit: sessão encerrada"
		var exitErr *ssh.ExitError
		if err != nil {
			if errors.As(err, &exitErr) {
				reason = "exit: " + err.Error()
			} else {
				reason = "lost: " + err.Error()
			}
		}
		SSHClose(id)
		sink.OnClosed(reason)
	}()
	return id, nil
}

func getTerm(id int) (*termSession, error) {
	sessMu.Lock()
	defer sessMu.Unlock()
	t := terms[id]
	if t == nil {
		return nil, errors.New("sessão não encontrada")
	}
	return t, nil
}

// SSHWrite envia teclas/dados para o shell.
func SSHWrite(id int, data []byte) error {
	t, err := getTerm(id)
	if err != nil {
		return err
	}
	_, err = t.stdin.Write(data)
	return err
}

// SSHResize ajusta o tamanho do terminal.
func SSHResize(id, cols, rows int) error {
	t, err := getTerm(id)
	if err != nil {
		return err
	}
	return t.session.WindowChange(rows, cols)
}

// SSHClose encerra a sessão.
func SSHClose(id int) {
	sessMu.Lock()
	t := terms[id]
	delete(terms, id)
	sessMu.Unlock()
	if t != nil {
		t.session.Close()
		t.conn.client.Close()
	}
}

func closeAllSessions() {
	sessMu.Lock()
	ids := make([]int, 0, len(terms))
	for id := range terms {
		ids = append(ids, id)
	}
	sessMu.Unlock()
	for _, id := range ids {
		SSHClose(id)
	}
	closeAllSFTP()
}

// keepAlive pinga o servidor a cada 15 s; se não responder, fecha a conexão
// (o terminal então recebe "lost:" e o app pode reconectar).
func keepAlive(c *ssh.Client, stop chan struct{}) {
	t := time.NewTicker(15 * time.Second)
	defer t.Stop()
	for {
		select {
		case <-stop:
			return
		case <-t.C:
			done := make(chan error, 1)
			go func() {
				_, _, err := c.SendRequest("keepalive@openssh.com", true, nil)
				done <- err
			}()
			select {
			case err := <-done:
				if err != nil {
					c.Close()
					return
				}
			case <-time.After(20 * time.Second):
				c.Close()
				return
			case <-stop:
				return
			}
		}
	}
}
