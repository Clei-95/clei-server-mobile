//go:build tools

// Mantém golang.org/x/mobile no go.mod (necessário para gomobile bind).
package core

import _ "golang.org/x/mobile/bind"
