// Package core é o núcleo do Clei Mobile: coloca o app na tailnet via tsnet
// (sem o app oficial do Tailscale) e oferece SSH, SFTP, proxy web e HTTP.
//
// É compilado como .aar com gomobile. Só tipos simples cruzam a ponte
// (string, []byte, int, bool, error e interfaces exportadas).
package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime/debug"
	"strings"
	"sync"
	"time"

	"tailscale.com/envknob"
	"tailscale.com/ipn"
	"tailscale.com/net/netmon"
	"tailscale.com/tsnet"
)

// Platform é implementado pelo lado Android (Kotlin).
type Platform interface {
	// GetInterfaces devolve as interfaces de rede em JSON (ver netif.go).
	// O Android bloqueia net.Interfaces() para apps, então o Go pergunta ao Kotlin.
	GetInterfaces() string
	// StateRead devolve o estado salvo para a chave, ou vazio se não existir.
	StateRead(key string) []byte
	// StateWrite salva (criptografado no Keystore) o estado. value vazio = apagar.
	StateWrite(key string, value []byte)
	// Log recebe mensagens de diagnóstico.
	Log(msg string)
}

type statusInfo struct {
	State    string   `json:"state"`
	AuthURL  string   `json:"authUrl,omitempty"`
	IPs      []string `json:"ips,omitempty"`
	Hostname string   `json:"hostname,omitempty"`
	Error    string   `json:"error,omitempty"`
}

var (
	mu     sync.Mutex
	plat   Platform
	srv    *tsnet.Server
	cancel context.CancelFunc
	status = statusInfo{State: "Stopped"}
)

// Init registra a plataforma. Chamar uma vez antes de Start.
// crashLogPath: arquivo onde um panic/crash fatal do Go é gravado (diagnóstico).
func Init(p Platform, crashLogPath string) {
	mu.Lock()
	defer mu.Unlock()
	plat = p
	if crashLogPath != "" {
		if f, err := os.OpenFile(crashLogPath, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0600); err == nil {
			debug.SetCrashOutput(f, debug.CrashOptions{})
			f.Close() // SetCrashOutput duplica o descritor
		}
	}
	// Não enviar logs para os servidores da Tailscale.
	envknob.SetNoLogsNoSupport()
	netmon.RegisterInterfaceGetter(platformInterfaces)
}

// SetDefaultRouteInterface informa qual interface (wlan0, rmnet0...) é a rota padrão.
func SetDefaultRouteInterface(name string) {
	if name != "" {
		setDefaultRoute(name)
	}
}

// Start conecta à tailnet em segundo plano. Acompanhe com Status().
//   - dir: pasta privada do app (logs/certificados do tsnet)
//   - authKey: opcional; vazio = login interativo (Status().authUrl)
//   - controlURL: vazio = Tailscale oficial; ou a URL do seu Headscale
func Start(dir, hostname, authKey, controlURL string) error {
	mu.Lock()
	defer mu.Unlock()
	if plat == nil {
		return errors.New("core: Init não foi chamado")
	}
	if srv != nil {
		return nil
	}
	if err := prepareDirs(dir); err != nil {
		return err
	}
	s := &tsnet.Server{
		Dir:        dir,
		Hostname:   hostname,
		AuthKey:    authKey,
		ControlURL: controlURL,
		Store:      platformStore{},
		Logf:       func(string, ...any) {}, // backend é muito verboso
		UserLogf:   func(f string, a ...any) { plat.Log(fmt.Sprintf(f, a...)) },
	}
	ctx, c := context.WithCancel(context.Background())
	srv, cancel = s, c
	status = statusInfo{State: "Starting", Hostname: hostname}
	go watch(ctx, s)
	return nil
}

// prepareDirs aponta as pastas que o Tailscale procura para dentro da pasta
// privada do app. No Android não existe /var/lib, cache de usuário nem /tmp
// graváveis, e sem isso o logpolicy entra em panic
// ("no safe place found to store log state").
func prepareDirs(dir string) error {
	logs := filepath.Join(dir, "logs")
	tmp := filepath.Join(dir, "tmp")
	cache := filepath.Join(dir, "cache")
	for _, d := range []string{dir, logs, tmp, cache} {
		if err := os.MkdirAll(d, 0700); err != nil {
			return fmt.Errorf("criar %s: %w", d, err)
		}
	}
	os.Setenv("TS_LOGS_DIR", logs)
	os.Setenv("TMPDIR", tmp)
	os.Setenv("XDG_CACHE_HOME", cache)
	if os.Getenv("HOME") == "" {
		os.Setenv("HOME", dir)
	}
	return nil
}

// Stop desconecta da tailnet e fecha proxies e sessões.
func Stop() {
	closeAllSessions()
	stopAllProxies()
	mu.Lock()
	s, c := srv, cancel
	srv, cancel = nil, nil
	status = statusInfo{State: "Stopped"}
	mu.Unlock()
	if c != nil {
		c()
	}
	if s != nil {
		s.Close()
	}
}

// Status devolve o estado atual em JSON:
// {"state":"Running|NeedsLogin|Starting|Stopped|Error","authUrl":..,"ips":[..]}
func Status() string {
	mu.Lock()
	defer mu.Unlock()
	b, _ := json.Marshal(status)
	return string(b)
}

func setStatus(f func(s *statusInfo)) {
	mu.Lock()
	f(&status)
	mu.Unlock()
}

func server() (*tsnet.Server, error) {
	mu.Lock()
	defer mu.Unlock()
	if srv == nil {
		return nil, errors.New("não conectado à tailnet")
	}
	return srv, nil
}

func watch(ctx context.Context, s *tsnet.Server) {
	// A inicialização do tsnet roda nesta goroutine (LocalClient -> Start);
	// um panic aqui vira erro na tela em vez de derrubar o app.
	defer func() {
		if r := recover(); r != nil {
			msg := fmt.Sprintf("panic ao iniciar: %v", r)
			plat.Log(msg + "\n" + string(debug.Stack()))
			setStatus(func(st *statusInfo) { st.State, st.Error = "Error", msg })
			mu.Lock()
			if srv == s {
				srv, cancel = nil, nil
			}
			mu.Unlock()
		}
	}()
	lc, err := s.LocalClient()
	if err != nil {
		setStatus(func(st *statusInfo) { st.State, st.Error = "Error", err.Error() })
		return
	}
	for ctx.Err() == nil {
		w, err := lc.WatchIPNBus(ctx, ipn.NotifyInitialState)
		if err != nil {
			time.Sleep(time.Second)
			continue
		}
		for {
			n, err := w.Next()
			if err != nil {
				break
			}
			if n.ErrMessage != nil {
				msg := *n.ErrMessage
				setStatus(func(st *statusInfo) { st.Error = msg })
			}
			if n.BrowseToURL != nil {
				u := *n.BrowseToURL
				setStatus(func(st *statusInfo) { st.AuthURL = u })
			}
			if n.State != nil {
				state := n.State.String()
				var ips []string
				if *n.State == ipn.Running {
					if st, err := lc.Status(ctx); err == nil {
						for _, ip := range st.TailscaleIPs {
							ips = append(ips, ip.String())
						}
					}
				}
				setStatus(func(st *statusInfo) {
					st.State, st.IPs = state, ips
					if state == "Running" {
						st.AuthURL, st.Error = "", ""
					}
				})
			}
		}
		w.Close()
	}
}

// platformStore guarda o estado do nó (chaves da máquina/nó) via Kotlin.
type platformStore struct{}

func (platformStore) ReadState(id ipn.StateKey) ([]byte, error) {
	b := plat.StateRead(string(id))
	if len(b) == 0 {
		return nil, ipn.ErrStateNotExist
	}
	return b, nil
}

func (platformStore) WriteState(id ipn.StateKey, bs []byte) error {
	plat.StateWrite(string(id), bs)
	return nil
}

// Logout remove este aparelho da tailnet e apaga o estado local.
func Logout() error {
	s, err := server()
	if err != nil {
		return err
	}
	lc, err := s.LocalClient()
	if err != nil {
		return err
	}
	ctx, c := context.WithTimeout(context.Background(), 10*time.Second)
	defer c()
	err = lc.Logout(ctx)
	Stop()
	return err
}

func splitHostPort(host string, port int) string {
	if strings.Contains(host, ":") && !strings.HasPrefix(host, "[") {
		return fmt.Sprintf("[%s]:%d", host, port)
	}
	return fmt.Sprintf("%s:%d", host, port)
}
