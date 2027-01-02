package snapshot

import (
	"bufio"
	"bytes"
	"context"
	"crypto/sha1"
	"encoding/binary"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

type indexStat struct {
	ctimeSec  uint32
	ctimeNsec uint32
	mtimeSec  uint32
	mtimeNsec uint32
	dev       uint32
	ino       uint32
	uid       uint32
	gid       uint32
	size      uint32
}

type indexEntry struct {
	path string
	mode uint32
	sha1 [20]byte
	stat indexStat
}

type coldItem struct {
	rel  string
	data []byte
	mode uint32
	sha1 [20]byte
	stat indexStat
	ok   bool
}

func quoteFastImportPath(p string) string {
	needsQuote := p[0] == '"'
	if !needsQuote {
		for i := 0; i < len(p); i++ {
			c := p[i]
			if c < 0x20 || c == '\\' || c == '"' {
				needsQuote = true
				break
			}
		}
	}
	if !needsQuote {
		return p
	}
	var b strings.Builder
	b.Grow(len(p) + 4)
	b.WriteByte('"')
	for i := 0; i < len(p); i++ {
		switch c := p[i]; c {
		case '\\':
			b.WriteString(`\\`)
		case '"':
			b.WriteString(`\"`)
		case '\n':
			b.WriteString(`\n`)
		case '\r':
			b.WriteString(`\r`)
		default:
			if c < 0x20 {
				fmt.Fprintf(&b, `\%03o`, c)
			} else {
				b.WriteByte(c)
			}
		}
	}
	b.WriteByte('"')
	return b.String()
}

func gitBlobSHA1(data []byte) [20]byte {
	var hdr [32]byte
	prefix := append(hdr[:0], "blob "...)
	prefix = strconv.AppendInt(prefix, int64(len(data)), 10)
	prefix = append(prefix, 0)
	h := sha1.New()
	_, _ = h.Write(prefix)
	_, _ = h.Write(data)
	var sum [20]byte
	h.Sum(sum[:0])
	return sum
}

func readColdBatch(realRoot string, maxFileBytes int64, rels []string, out []coldItem) {
	var st syscall.Stat_t
	for i, rel := range rels {
		full := filepath.Join(realRoot, rel)
		if err := syscall.Lstat(full, &st); err != nil {
			continue
		}
		ft := st.Mode & syscall.S_IFMT
		if ft == syscall.S_IFDIR {
			continue
		}
		var mode uint32
		var data []byte
		if ft == syscall.S_IFLNK {
			target, err := os.Readlink(full)
			if err != nil {
				continue
			}
			mode = 0o120000
			data = []byte(target)
		} else if ft == syscall.S_IFREG {
			if st.Size > maxFileBytes {
				continue
			}
			// Open with O_NOFOLLOW|O_NONBLOCK and cap read length to avoid
			// symlink/FIFO/growth TOCTOU between Lstat and reading contents.
			fd, err := syscall.Open(full, syscall.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
			if err != nil {
				continue
			}
			f := os.NewFile(uintptr(fd), full)
			var fst syscall.Stat_t
			if err := syscall.Fstat(fd, &fst); err != nil || fst.Mode&syscall.S_IFMT != syscall.S_IFREG || fst.Size > maxFileBytes {
				_ = f.Close()
				continue
			}
			data, err = io.ReadAll(io.LimitReader(f, maxFileBytes+1))
			_ = f.Close()
			if err != nil || int64(len(data)) > maxFileBytes {
				continue
			}
			// Git only considers owner execute (S_IXUSR, 0o100) for file mode.
			if fst.Mode&0o100 != 0 {
				mode = 0o100755
			} else {
				mode = 0o100644
			}
			st = fst
		} else {
			continue
		}
		stat := fillIndexStat(&st)
		// Git records the target string length for symlinks.
		stat.size = uint32(len(data))
		out[i] = coldItem{
			rel:  rel,
			data: data,
			mode: mode,
			sha1: gitBlobSHA1(data),
			stat: stat,
			ok:   true,
		}
	}
}

// writeGitIndexV2 writes a complete Git DIRC v2 index file atomically with
// exact stat cache entries so subsequent `git status` / `update-index` never
// need to re-hash files committed during the cold snapshot.
func writeGitIndexV2(indexPath string, entries []indexEntry) error {
	sort.Slice(entries, func(i, j int) bool {
		return entries[i].path < entries[j].path
	})
	dir := filepath.Dir(indexPath)
	tmp, err := os.CreateTemp(dir, ".ruyi-index-*")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	cleanup := func() {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
	}

	h := sha1.New()
	bw := bufio.NewWriterSize(tmp, 256<<10)
	var hdr [12]byte
	copy(hdr[0:4], "DIRC")
	binary.BigEndian.PutUint32(hdr[4:8], 2)
	binary.BigEndian.PutUint32(hdr[8:12], uint32(len(entries)))
	if _, err := bw.Write(hdr[:]); err != nil {
		cleanup()
		return err
	}
	_, _ = h.Write(hdr[:])

	var fixed [62]byte
	var zeros [8]byte
	for i := range entries {
		e := &entries[i]
		binary.BigEndian.PutUint32(fixed[0:4], e.stat.ctimeSec)
		binary.BigEndian.PutUint32(fixed[4:8], e.stat.ctimeNsec)
		binary.BigEndian.PutUint32(fixed[8:12], e.stat.mtimeSec)
		binary.BigEndian.PutUint32(fixed[12:16], e.stat.mtimeNsec)
		binary.BigEndian.PutUint32(fixed[16:20], e.stat.dev)
		binary.BigEndian.PutUint32(fixed[20:24], e.stat.ino)
		binary.BigEndian.PutUint32(fixed[24:28], e.mode)
		binary.BigEndian.PutUint32(fixed[28:32], e.stat.uid)
		binary.BigEndian.PutUint32(fixed[32:36], e.stat.gid)
		binary.BigEndian.PutUint32(fixed[36:40], e.stat.size)
		copy(fixed[40:60], e.sha1[:])
		nameLen := len(e.path)
		if nameLen > 0x0FFF {
			nameLen = 0x0FFF
		}
		binary.BigEndian.PutUint16(fixed[60:62], uint16(nameLen))
		pad := 8 - ((62 + len(e.path)) % 8)
		if _, err := bw.Write(fixed[:]); err != nil {
			cleanup()
			return err
		}
		if _, err := bw.WriteString(e.path); err != nil {
			cleanup()
			return err
		}
		if _, err := bw.Write(zeros[:pad]); err != nil {
			cleanup()
			return err
		}
		_, _ = h.Write(fixed[:])
		_, _ = h.Write([]byte(e.path))
		_, _ = h.Write(zeros[:pad])
	}
	var sum [20]byte
	h.Sum(sum[:0])
	if _, err := bw.Write(sum[:]); err != nil {
		cleanup()
		return err
	}
	if err := bw.Flush(); err != nil {
		cleanup()
		return err
	}
	if err := tmp.Close(); err != nil {
		_ = os.Remove(tmpName)
		return err
	}
	if err := os.Rename(tmpName, indexPath); err != nil {
		_ = os.Remove(tmpName)
		return err
	}
	return nil
}

// createColdSnapshotFastImport creates the initial shadow commit as a single
// packfile via `git fast-import` using parallel Go readers, then writes the
// stat-populated Git index directly so neither loose object creation nor a
// second full-tree re-hash occurs.
func (s *ShadowGit) createColdSnapshotFastImport(repoDir, realRoot, label string, paths []string) (string, error) {
	timeout := defaultGitTimeout
	if s.GitTimeout > 0 {
		timeout = s.GitTimeout
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()

	cmd := exec.CommandContext(ctx, s.GitBinary, "--git-dir", repoDir, "fast-import", "--quiet", "--done")
	cmd.Dir = realRoot
	cmd.Env = s.gitEnv(repoDir, realRoot, true, false)
	stdinPipe, err := cmd.StdinPipe()
	if err != nil {
		return "", err
	}
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Start(); err != nil {
		_ = stdinPipe.Close()
		return "", err
	}

	bw := bufio.NewWriterSize(stdinPipe, 512<<10)
	if label == "" {
		label = "snapshot"
	}
	fmt.Fprintf(bw, "commit refs/ruyi/shadow\ncommitter ruyi <ruyi@localhost> %d +0000\ndata %d\n%s\n", time.Now().Unix(), len(label), label)

	workers := runtime.GOMAXPROCS(0)
	if workers > 8 {
		workers = 8
	}
	if workers < 1 {
		workers = 1
	}

	const batchSize = 512
	type batchResult struct {
		items []coldItem
	}
	entries := make([]indexEntry, 0, len(paths))
	var writeErr error
	var hdrBuf [256]byte

	// Process in bounded windows so memory stays proportional to workers*batchSize
	// instead of holding all file contents for a 100k-file repo simultaneously.
	windowSize := workers * batchSize
	for base := 0; base < len(paths) && writeErr == nil; base += windowSize {
		end := base + windowSize
		if end > len(paths) {
			end = len(paths)
		}
		chunk := paths[base:end]
		numBatches := (len(chunk) + batchSize - 1) / batchSize
		results := make([]batchResult, numBatches)

		var wg sync.WaitGroup
		wg.Add(numBatches)
		for b := 0; b < numBatches; b++ {
			lo := b * batchSize
			hi := lo + batchSize
			if hi > len(chunk) {
				hi = len(chunk)
			}
			res := make([]coldItem, hi-lo)
			results[b].items = res
			go func(rels []string, out []coldItem) {
				defer wg.Done()
				readColdBatch(realRoot, s.MaxFileBytes, rels, out)
			}(chunk[lo:hi], res)
		}
		wg.Wait()

		for _, br := range results {
			for i := range br.items {
				it := &br.items[i]
				if !it.ok {
					continue
				}
				line := hdrBuf[:0]
				line = append(line, "M "...)
				if it.mode == 0o120000 {
					line = append(line, "120000 inline "...)
				} else if it.mode == 0o100755 {
					line = append(line, "100755 inline "...)
				} else {
					line = append(line, "100644 inline "...)
				}
				line = append(line, quoteFastImportPath(it.rel)...)
				line = append(line, "\ndata "...)
				line = strconv.AppendInt(line, int64(len(it.data)), 10)
				line = append(line, '\n')
				if _, err := bw.Write(line); err != nil {
					writeErr = err
					break
				}
				if _, err := bw.Write(it.data); err != nil {
					writeErr = err
					break
				}
				if err := bw.WriteByte('\n'); err != nil {
					writeErr = err
					break
				}
				entries = append(entries, indexEntry{
					path: it.rel,
					mode: it.mode,
					sha1: it.sha1,
					stat: it.stat,
				})
				it.data = nil
			}
			if writeErr != nil {
				break
			}
		}
	}

	if writeErr == nil {
		_, writeErr = bw.WriteString("done\n")
	}
	if writeErr == nil {
		writeErr = bw.Flush()
	}
	_ = stdinPipe.Close()
	waitErr := cmd.Wait()
	if writeErr != nil {
		return "", fmt.Errorf("git fast-import write failed: %w", writeErr)
	}
	if waitErr != nil {
		return "", fmt.Errorf("git fast-import failed: %s", strings.TrimSpace(stderr.String()))
	}

	indexPath := filepath.Join(repoDir, "index")
	if err := writeGitIndexV2(indexPath, entries); err != nil {
		return "", err
	}
	// Upgrade the stat-populated index to v4, untrackedCache, and splitIndex
	// without re-hashing any committed blobs, then prime the TREE cache-tree
	// and untrackedCache once so the very first warm snapshot hits fast paths
	// without a priming spike.
	_, _ = s.gitCmd(repoDir, realRoot, []string{"update-index", "--index-version", "4", "--untracked-cache", "--split-index"}, nil, true)
	_, _ = s.gitCmdOpt(repoDir, realRoot, []string{"write-tree"}, nil, true, true)
	_, _ = s.gitCmdOpt(repoDir, realRoot, []string{"status", "--porcelain=v1", "-z", "-uall", "--no-renames"}, nil, true, true)
	oid := s.readShadowRef(repoDir, realRoot)
	if oid == "" {
		return "", fmt.Errorf("git fast-import did not create refs/ruyi/shadow")
	}
	return oid, nil
}
