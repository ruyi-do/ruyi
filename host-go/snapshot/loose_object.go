package snapshot

import (
	"bytes"
	"compress/zlib"
	"crypto/sha1"
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"time"
)

func writeLooseObject(repoDir, objType string, content []byte) (string, error) {
	var hdrBuf [64]byte
	hdr := append(hdrBuf[:0], objType...)
	hdr = append(hdr, ' ')
	hdr = strconv.AppendInt(hdr, int64(len(content)), 10)
	hdr = append(hdr, 0)

	h := sha1.New()
	_, _ = h.Write(hdr)
	_, _ = h.Write(content)
	var sum [20]byte
	h.Sum(sum[:0])
	oid := hex.EncodeToString(sum[:])

	objPath := filepath.Join(repoDir, "objects", oid[:2], oid[2:])
	if _, err := os.Stat(objPath); err == nil {
		return oid, nil
	}
	objDir := filepath.Dir(objPath)
	if err := os.MkdirAll(objDir, 0o700); err != nil {
		return "", err
	}

	var zbuf bytes.Buffer
	zw, err := zlib.NewWriterLevel(&zbuf, zlib.BestSpeed)
	if err != nil {
		return "", err
	}
	if _, err := zw.Write(hdr); err != nil {
		_ = zw.Close()
		return "", err
	}
	if _, err := zw.Write(content); err != nil {
		_ = zw.Close()
		return "", err
	}
	if err := zw.Close(); err != nil {
		return "", err
	}

	tmp, err := os.CreateTemp(objDir, ".ruyi-obj-*")
	if err != nil {
		return "", err
	}
	tmpName := tmp.Name()
	if _, err := tmp.Write(zbuf.Bytes()); err != nil {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
		return "", err
	}
	if err := tmp.Close(); err != nil {
		_ = os.Remove(tmpName)
		return "", err
	}
	if err := os.Rename(tmpName, objPath); err != nil {
		_ = os.Remove(tmpName)
		// Another writer may have placed the content-addressed object already.
		if _, statErr := os.Stat(objPath); statErr == nil {
			return oid, nil
		}
		return "", err
	}
	return oid, nil
}

// writeLooseCommit writes a Git commit object directly without spawning
// `git commit-tree`, saving one process fork/exec (~10-15 ms) per snapshot.
func writeLooseCommit(repoDir, tree, parent, label string) (string, error) {
	now := time.Now().Unix()
	var buf bytes.Buffer
	buf.Grow(160 + len(label))
	buf.WriteString("tree ")
	buf.WriteString(tree)
	buf.WriteByte('\n')
	if parent != "" {
		buf.WriteString("parent ")
		buf.WriteString(parent)
		buf.WriteByte('\n')
	}
	fmt.Fprintf(&buf, "author ruyi <ruyi@localhost> %d +0000\n", now)
	fmt.Fprintf(&buf, "committer ruyi <ruyi@localhost> %d +0000\n\n", now)
	buf.WriteString(label)
	if !bytes.HasSuffix(buf.Bytes(), []byte("\n")) {
		buf.WriteByte('\n')
	}
	return writeLooseObject(repoDir, "commit", buf.Bytes())
}
