package core

import (
	"crypto/rand"
	"encoding/json"
	"errors"
	"strings"
	"unicode/utf8"

	"golang.org/x/crypto/argon2"
	"golang.org/x/crypto/chacha20poly1305"
)

// Backup das configurações: JSON com o conteúdo cifrado por uma senha.
//
//	chave = Argon2id(senha, salt; t=3, 64 MiB, p=4)
//	data  = XChaCha20-Poly1305(chave, nonce, conteúdo, aad = formato e versão)
//
// Os parâmetros são fixos por versão (não vêm do arquivo): um arquivo
// adulterado não consegue enfraquecer a derivação nem estourar a memória.
const (
	backupFormat  = "clei-server-backup"
	backupVersion = 1
	backupAAD     = "clei-server-backup/1"
	backupMinPass = 8
)

type backupFile struct {
	Format  string `json:"format"`
	Version int    `json:"version"`
	Salt    []byte `json:"salt"`
	Nonce   []byte `json:"nonce"`
	Data    []byte `json:"data"`
}

func backupKey(password string, salt []byte) []byte {
	return argon2.IDKey([]byte(password), salt, 3, 64*1024, 4, chacha20poly1305.KeySize)
}

// BackupEncrypt cifra plain com a senha e devolve o conteúdo do arquivo.
func BackupEncrypt(plain, password string) (string, error) {
	if utf8.RuneCountInString(password) < backupMinPass {
		return "", errors.New("BACKUP_SHORT_PASSWORD")
	}
	f := backupFile{Format: backupFormat, Version: backupVersion,
		Salt: make([]byte, 16), Nonce: make([]byte, chacha20poly1305.NonceSizeX)}
	if _, err := rand.Read(f.Salt); err != nil {
		return "", err
	}
	if _, err := rand.Read(f.Nonce); err != nil {
		return "", err
	}
	aead, err := chacha20poly1305.NewX(backupKey(password, f.Salt))
	if err != nil {
		return "", err
	}
	f.Data = aead.Seal(nil, f.Nonce, []byte(plain), []byte(backupAAD))
	out, err := json.MarshalIndent(f, "", "  ")
	return string(out), err
}

// BackupDecrypt abre um arquivo do BackupEncrypt. Erros: BACKUP_INVALID (não é
// um backup), BACKUP_NEWER (feito por uma versão mais nova do app) e
// BACKUP_PASSWORD (senha errada ou arquivo alterado).
func BackupDecrypt(file, password string) (string, error) {
	var f backupFile
	// Alguns editores colocam um BOM no começo do arquivo.
	if err := json.Unmarshal([]byte(strings.TrimPrefix(file, "\ufeff")), &f); err != nil || f.Format != backupFormat {
		return "", errors.New("BACKUP_INVALID")
	}
	if f.Version > backupVersion {
		return "", errors.New("BACKUP_NEWER")
	}
	if f.Version != backupVersion || len(f.Salt) != 16 || len(f.Nonce) != chacha20poly1305.NonceSizeX {
		return "", errors.New("BACKUP_INVALID")
	}
	aead, err := chacha20poly1305.NewX(backupKey(password, f.Salt))
	if err != nil {
		return "", err
	}
	plain, err := aead.Open(nil, f.Nonce, f.Data, []byte(backupAAD))
	if err != nil {
		return "", errors.New("BACKUP_PASSWORD")
	}
	return string(plain), nil
}
