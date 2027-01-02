//go:build darwin

package snapshot

import "syscall"

func fillIndexStat(st *syscall.Stat_t) indexStat {
	return indexStat{
		ctimeSec:  uint32(st.Ctimespec.Sec),
		ctimeNsec: uint32(st.Ctimespec.Nsec),
		mtimeSec:  uint32(st.Mtimespec.Sec),
		mtimeNsec: uint32(st.Mtimespec.Nsec),
		dev:       uint32(st.Dev),
		ino:       uint32(st.Ino),
		uid:       st.Uid,
		gid:       st.Gid,
		size:      uint32(st.Size),
	}
}
