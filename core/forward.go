package core

import (
	"fmt"
	"io"
	"net"
	"strconv"
	"sync"
)

// Túneis SSH (redirecionamento local de portas): o app escuta em
// 127.0.0.1:porta e cada conexão sai pelo SSH até host:porta no servidor.

type forward struct {
	ln     net.Listener
	sftpID int
	conns  sync.WaitGroup
}

var (
	fwdMu sync.Mutex
	fwds  = map[int]*forward{}
)

// ForwardStart abre o túnel usando a conexão SSH da sessão SFTP [id].
// localPort 0 escolhe uma porta livre. Devolve a porta local.
func ForwardStart(id int, remoteHost string, remotePort int, localPort int) (int, error) {
	sftpMu.Lock()
	s := sftps[id]
	sftpMu.Unlock()
	if s == nil {
		return 0, fmt.Errorf("sessão SFTP não encontrada")
	}
	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", localPort))
	if err != nil {
		return 0, err
	}
	port := ln.Addr().(*net.TCPAddr).Port
	f := &forward{ln: ln, sftpID: id}
	fwdMu.Lock()
	fwds[port] = f
	fwdMu.Unlock()
	target := net.JoinHostPort(remoteHost, strconv.Itoa(remotePort))
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func() {
				defer c.Close()
				r, err := s.conn.client.Dial("tcp", target)
				if err != nil {
					return
				}
				defer r.Close()
				done := make(chan struct{}, 2)
				go func() { io.Copy(r, c); done <- struct{}{} }()
				go func() { io.Copy(c, r); done <- struct{}{} }()
				<-done
			}()
		}
	}()
	return port, nil
}

// ForwardTest tenta uma conexão pelo túnel (para saber se o destino responde).
func ForwardTest(id int, remoteHost string, remotePort int) error {
	sftpMu.Lock()
	s := sftps[id]
	sftpMu.Unlock()
	if s == nil {
		return fmt.Errorf("sessão SFTP não encontrada")
	}
	c, err := s.conn.client.Dial("tcp", net.JoinHostPort(remoteHost, strconv.Itoa(remotePort)))
	if err != nil {
		return err
	}
	return c.Close()
}

// ForwardStop fecha o túnel da porta local.
func ForwardStop(port int) {
	fwdMu.Lock()
	f := fwds[port]
	delete(fwds, port)
	fwdMu.Unlock()
	if f != nil {
		f.ln.Close()
	}
}
