//go:build !darwin

package httpapi

import (
	"errors"
	"os"
)

func openPTYPair() (master, slave *os.File, err error) {
	return nil, nil, errors.New("interactive PTY terminal is currently supported on macOS only")
}

func setPTYWindowSize(_ uintptr, _, _ int) error {
	return nil
}
