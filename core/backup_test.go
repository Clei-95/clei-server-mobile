package core

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestBackupIdaEVolta(t *testing.T) {
	const plain = `{"servers":[{"host":"meu-servidor","password":"segredo-ção"}]}`
	const pass = "uma senha boa"
	a, err := BackupEncrypt(plain, pass)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(a, "segredo") || strings.Contains(a, "meu-servidor") {
		t.Fatal("conteúdo aparece no arquivo")
	}
	if got, err := BackupDecrypt("\ufeff"+a, pass); err != nil || got != plain {
		t.Fatalf("got %q, %v", got, err)
	}
	b, _ := BackupEncrypt(plain, pass)
	if a == b {
		t.Fatal("salt/nonce repetidos")
	}
}

func TestBackupErros(t *testing.T) {
	want := func(name string, err error, code string) {
		t.Helper()
		if err == nil || err.Error() != code {
			t.Errorf("%s: %v, esperado %s", name, err, code)
		}
	}
	_, err := BackupEncrypt("x", "curta")
	want("senha curta", err, "BACKUP_SHORT_PASSWORD")

	ok, _ := BackupEncrypt("conteúdo", "uma senha boa")
	_, err = BackupDecrypt(ok, "outra senha")
	want("senha errada", err, "BACKUP_PASSWORD")
	_, err = BackupDecrypt("não é json", "uma senha boa")
	want("lixo", err, "BACKUP_INVALID")
	_, err = BackupDecrypt(`{"version":1}`, "uma senha boa")
	want("outro json", err, "BACKUP_INVALID")

	change := func(f func(*backupFile)) string {
		var b backupFile
		if err := json.Unmarshal([]byte(ok), &b); err != nil {
			t.Fatal(err)
		}
		f(&b)
		s, _ := json.Marshal(b)
		return string(s)
	}
	_, err = BackupDecrypt(change(func(b *backupFile) { b.Data[0] ^= 1 }), "uma senha boa")
	want("alterado", err, "BACKUP_PASSWORD")
	_, err = BackupDecrypt(change(func(b *backupFile) { b.Version = 2 }), "uma senha boa")
	want("versão nova", err, "BACKUP_NEWER")
	_, err = BackupDecrypt(change(func(b *backupFile) { b.Nonce = b.Nonce[:3] }), "uma senha boa")
	want("nonce curto", err, "BACKUP_INVALID")
}
