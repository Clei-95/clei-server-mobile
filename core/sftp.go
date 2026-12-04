package core

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"sort"
	"strings"
	"sync"

	"github.com/pkg/sftp"
)

// ProgressSink recebe o progresso de upload/download (implementado no Kotlin).
// OnProgress devolve false para cancelar a transferência.
type ProgressSink interface {
	OnProgress(done, total int64) bool
}

var errCancelled = errors.New("cancelado")

type sftpSession struct {
	conn   *sshConn
	client *sftp.Client
}

var (
	sftpMu   sync.Mutex
	sftpNext = 1
	sftps    = map[int]*sftpSession{}
)

// SFTPOpen abre uma sessão de arquivos (mesmos parâmetros de SSHOpen).
func SFTPOpen(host string, port int, user, privateKey, password, knownFingerprint string) (int, error) {
	conn, err := dialSSH(host, port, user, privateKey, password, knownFingerprint)
	if err != nil {
		return 0, err
	}
	c, err := sftp.NewClient(conn.client)
	if err != nil {
		conn.client.Close()
		return 0, err
	}
	sftpMu.Lock()
	id := sftpNext
	sftpNext++
	sftps[id] = &sftpSession{conn: conn, client: c}
	sftpMu.Unlock()
	return id, nil
}

func getSFTP(id int) (*sftp.Client, error) {
	sftpMu.Lock()
	defer sftpMu.Unlock()
	s := sftps[id]
	if s == nil {
		return nil, errors.New("sessão SFTP não encontrada")
	}
	return s.client, nil
}

type fileEntry struct {
	Name    string `json:"name"`
	Path    string `json:"path"`
	Dir     bool   `json:"dir"`
	Size    int64  `json:"size"`
	Mode    string `json:"mode"`
	ModTime int64  `json:"modTime"`
}

// SFTPHome devolve o diretório inicial do usuário.
func SFTPHome(id int) (string, error) {
	c, err := getSFTP(id)
	if err != nil {
		return "", err
	}
	return c.Getwd()
}

// SFTPList lista um diretório em JSON (pastas primeiro).
func SFTPList(id int, dir string) (string, error) {
	c, err := getSFTP(id)
	if err != nil {
		return "", err
	}
	infos, err := c.ReadDir(dir)
	if err != nil {
		return "", err
	}
	out := make([]fileEntry, 0, len(infos))
	for _, fi := range infos {
		isDir := fi.IsDir()
		if fi.Mode()&os.ModeSymlink != 0 {
			if st, err := c.Stat(path.Join(dir, fi.Name())); err == nil {
				isDir = st.IsDir()
			}
		}
		out = append(out, fileEntry{
			Name: fi.Name(), Path: path.Join(dir, fi.Name()), Dir: isDir,
			Size: fi.Size(), Mode: fi.Mode().String(), ModTime: fi.ModTime().Unix(),
		})
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Dir != out[j].Dir {
			return out[i].Dir
		}
		return out[i].Name < out[j].Name
	})
	b, _ := json.Marshal(out)
	return string(b), nil
}

type progressWriter struct {
	w     io.Writer
	done  int64
	total int64
	sink  ProgressSink
	last  int64
}

func (p *progressWriter) Write(b []byte) (int, error) {
	n, err := p.w.Write(b)
	p.done += int64(n)
	if err == nil && p.sink != nil && (p.done-p.last >= 256*1024 || p.done == p.total) {
		p.last = p.done
		if !p.sink.OnProgress(p.done, p.total) && p.done != p.total {
			return n, errCancelled
		}
	}
	return n, err
}

// SFTPDownload baixa remote para o arquivo local.
func SFTPDownload(id int, remote, local string, sink ProgressSink) error {
	c, err := getSFTP(id)
	if err != nil {
		return err
	}
	src, err := c.Open(remote)
	if err != nil {
		return err
	}
	defer src.Close()
	st, _ := src.Stat()
	dst, err := os.Create(local)
	if err != nil {
		return err
	}
	defer dst.Close()
	var total int64
	if st != nil {
		total = st.Size()
	}
	_, err = io.Copy(&progressWriter{w: dst, total: total, sink: sink}, src)
	if err == errCancelled {
		dst.Close()
		os.Remove(local)
	}
	return err
}

// SFTPUpload envia o arquivo local para remote.
func SFTPUpload(id int, local, remote string, sink ProgressSink) error {
	c, err := getSFTP(id)
	if err != nil {
		return err
	}
	src, err := os.Open(local)
	if err != nil {
		return err
	}
	defer src.Close()
	st, _ := src.Stat()
	dst, err := c.Create(remote)
	if err != nil {
		return err
	}
	defer dst.Close()
	var total int64
	if st != nil {
		total = st.Size()
	}
	_, err = io.Copy(&progressWriter{w: dst, total: total, sink: sink}, src)
	if err == errCancelled {
		dst.Close()
		c.Remove(remote)
	}
	return err
}

// SFTPMkdir cria uma pasta.
func SFTPMkdir(id int, dir string) error {
	c, err := getSFTP(id)
	if err != nil {
		return err
	}
	return c.Mkdir(dir)
}

// SFTPRemove apaga um arquivo ou pasta vazia.
func SFTPRemove(id int, p string) error {
	c, err := getSFTP(id)
	if err != nil {
		return err
	}
	st, err := c.Stat(p)
	if err != nil {
		return err
	}
	if st.IsDir() {
		return c.RemoveDirectory(p)
	}
	return c.Remove(p)
}

// SFTPRename renomeia/move.
func SFTPRename(id int, from, to string) error {
	c, err := getSFTP(id)
	if err != nil {
		return err
	}
	return c.Rename(from, to)
}

// SFTPClose encerra a sessão de arquivos.
func SFTPClose(id int) {
	sftpMu.Lock()
	s := sftps[id]
	delete(sftps, id)
	sftpMu.Unlock()
	dockerForget(id)
	if s != nil {
		s.client.Close()
		s.conn.client.Close()
	}
}

func closeAllSFTP() {
	sftpMu.Lock()
	ids := make([]int, 0, len(sftps))
	for id := range sftps {
		ids = append(ids, id)
	}
	sftpMu.Unlock()
	for _, id := range ids {
		SFTPClose(id)
	}
}

// SFTPReadFile lê um arquivo inteiro (até maxBytes) — usado nas miniaturas.
func SFTPReadFile(id int, p string, maxBytes int) ([]byte, error) {
	c, err := getSFTP(id)
	if err != nil {
		return nil, err
	}
	st, err := c.Stat(p)
	if err != nil {
		return nil, err
	}
	if st.Size() > int64(maxBytes) {
		return nil, errors.New("arquivo grande demais para miniatura")
	}
	f, err := c.Open(p)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	return io.ReadAll(io.LimitReader(f, int64(maxBytes)))
}

// SFTPExec roda um comando no servidor pela mesma conexão SSH
// (cópia recursiva, remoção de pastas etc.). Devolve a saída combinada.
func SFTPExec(id int, cmd string) (string, error) {
	sftpMu.Lock()
	s := sftps[id]
	sftpMu.Unlock()
	if s == nil {
		return "", errors.New("sessão SFTP não encontrada")
	}
	sess, err := s.conn.client.NewSession()
	if err != nil {
		return "", err
	}
	defer sess.Close()
	out, err := sess.CombinedOutput(cmd)
	if err != nil {
		return string(out), fmt.Errorf("%v: %s", err, strings.TrimSpace(string(out)))
	}
	return string(out), nil
}

// SFTPMove move/renomeia sobrescrevendo o destino (posix-rename quando houver).
func SFTPMove(id int, from, to string) error {
	c, err := getSFTP(id)
	if err != nil {
		return err
	}
	if err := c.PosixRename(from, to); err == nil {
		return nil
	}
	return c.Rename(from, to)
}
