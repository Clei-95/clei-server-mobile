package core

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"encoding/pem"
	"strings"

	"golang.org/x/crypto/ssh"
)

// GenerateSSHKey cria um par Ed25519. Devolve JSON {private (PEM OpenSSH), public (authorized_keys)}.
func GenerateSSHKey(comment string) (string, error) {
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return "", err
	}
	block, err := ssh.MarshalPrivateKey(priv, comment)
	if err != nil {
		return "", err
	}
	sp, err := ssh.NewPublicKey(pub)
	if err != nil {
		return "", err
	}
	line := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(sp))) + " " + comment
	b, _ := json.Marshal(map[string]string{
		"private": string(pem.EncodeToMemory(block)),
		"public":  line,
	})
	return string(b), nil
}
