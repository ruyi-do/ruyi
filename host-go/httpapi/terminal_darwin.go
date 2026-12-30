//go:build darwin

package httpapi

import (
	"bytes"
	"fmt"
	"os"
	"syscall"
	"unsafe"
)

const (
	darwinTIOCPTYGRANT = 0x20007454
	darwinTIOCPTYUNLK  = 0x20007452
	darwinTIOCPTYGNAME = 0x40807453
)

func openPTYPair() (master, slave *os.File, err error) {
	mfd, err := syscall.Open("/dev/ptmx", syscall.O_RDWR|syscall.O_CLOEXEC, 0)
	if err != nil {
		return nil, nil, fmt.Errorf("open /dev/ptmx: %w", err)
	}
	master = os.NewFile(uintptr(mfd), "/dev/ptmx")
	cleanupMaster := func() { _ = master.Close() }

	if _, _, errno := syscall.Syscall(syscall.SYS_IOCTL, uintptr(mfd), darwinTIOCPTYGRANT, 0); errno != 0 {
		cleanupMaster()
		return nil, nil, fmt.Errorf("TIOCPTYGRANT: %w", errno)
	}
	if _, _, errno := syscall.Syscall(syscall.SYS_IOCTL, uintptr(mfd), darwinTIOCPTYUNLK, 0); errno != 0 {
		cleanupMaster()
		return nil, nil, fmt.Errorf("TIOCPTYUNLK: %w", errno)
	}
	var nameBuf [128]byte
	if _, _, errno := syscall.Syscall(syscall.SYS_IOCTL, uintptr(mfd), darwinTIOCPTYGNAME, uintptr(unsafe.Pointer(&nameBuf[0]))); errno != 0 {
		cleanupMaster()
		return nil, nil, fmt.Errorf("TIOCPTYGNAME: %w", errno)
	}
	nul := bytes.IndexByte(nameBuf[:], 0)
	if nul <= 0 {
		cleanupMaster()
		return nil, nil, fmt.Errorf("TIOCPTYGNAME returned invalid slave path")
	}
	name := string(nameBuf[:nul])
	sfd, err := syscall.Open(name, syscall.O_RDWR|syscall.O_NOCTTY|syscall.O_CLOEXEC, 0)
	if err != nil {
		cleanupMaster()
		return nil, nil, fmt.Errorf("open %s: %w", name, err)
	}
	return master, os.NewFile(uintptr(sfd), name), nil
}

func setPTYWindowSize(fd uintptr, cols, rows int) error {
	ws := struct {
		Rows   uint16
		Cols   uint16
		Xpixel uint16
		Ypixel uint16
	}{
		Rows: uint16(rows),
		Cols: uint16(cols),
	}
	_, _, errno := syscall.Syscall(syscall.SYS_IOCTL, fd, syscall.TIOCSWINSZ, uintptr(unsafe.Pointer(&ws)))
	if errno != 0 {
		return errno
	}
	return nil
}
