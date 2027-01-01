package ehabi

import (
	"bytes"
	"compress/zlib"
	"encoding/ascii85"
	"errors"
	"fmt"
	"io"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf16"
	"unicode/utf8"
)

// PDF text reading limits. MaxPDFFileBytes bounds the raw input PDF read from
// disk; MaxPDFTextBytes bounds the model-visible extracted text. Larger PDFs
// and streams that expand beyond the decoder budget fail with typed PDF
// errors instead of producing unbounded work.
const (
	MaxPDFFileBytes     = 20 * 1024 * 1024
	MaxPDFTextBytes     = 64 * 1024
	maxPDFDecodedStream = 32 * 1024 * 1024
	maxPDFTotalDecoded  = 64 * 1024 * 1024
	pdfTruncatedMarker  = "\n[pdf truncated]\n"
	pdfMinTJSpace       = -120.0
)

// PDFError is a typed PDF extraction failure. Code is one of PDF_INVALID,
// PDF_UNSUPPORTED, or PDF_TOO_LARGE and is returned verbatim to the model by
// the fs.read handler.
type PDFError struct {
	Code    string
	Message string
}

func (e *PDFError) Error() string {
	if e.Code == "" {
		return e.Message
	}
	return e.Code + ": " + e.Message
}

func newPDFError(code, format string, args ...any) *PDFError {
	return &PDFError{Code: code, Message: fmt.Sprintf(format, args...)}
}

// ExtractPDFText extracts plain text from a PDF's page content streams using
// only the Go standard library. It handles uncompressed, FlateDecode,
// LZWDecode (including EarlyChange), ASCIIHexDecode, and ASCII85Decode
// streams, literal and hex strings, TJ arrays, and the Tj, ', and " text
// operators. The returned text is trimmed
// and capped at MaxPDFTextBytes minus the truncation marker; callers that need
// the truncation flag use extractPDFText.
func ExtractPDFText(data []byte) (string, error) {
	text, _, err := extractPDFText(data)
	return text, err
}

func extractPDFText(data []byte) (string, bool, error) {
	if len(data) > MaxPDFFileBytes {
		return "", false, newPDFError("PDF_TOO_LARGE", "PDF file size %d exceeds limit %d bytes", len(data), MaxPDFFileBytes)
	}
	if len(data) == 0 {
		return "", false, newPDFError("PDF_INVALID", "empty PDF")
	}
	header := data
	if len(header) > 1024 {
		header = header[:1024]
	}
	if !bytes.Contains(header, []byte("%PDF-")) {
		return "", false, newPDFError("PDF_INVALID", "not a PDF (missing %%PDF- header)")
	}
	objects := scanPDFObjects(data)
	if len(objects) == 0 {
		return "", false, newPDFError("PDF_INVALID", "no PDF objects found")
	}
	if pdfHasEncrypt(data, objects) {
		return "", false, newPDFError("PDF_UNSUPPORTED", "encrypted PDFs are not supported")
	}

	writer := &pdfTextWriter{max: MaxPDFTextBytes - len(pdfTruncatedMarker)}
	unsupportedStreams := 0
	totalDecoded := 0
	for _, obj := range objects {
		if !obj.hasStream {
			continue
		}
		if !isPDFTextStreamCandidate(obj.dict) {
			continue
		}
		filters, filterPresent := pdfFilterNames(obj.dict)
		if filterPresent && len(filters) == 0 {
			unsupportedStreams++
			continue
		}
		decoded, err := decodePDFStream(obj.stream, filters, obj.dict)
		if err != nil {
			var pe *PDFError
			if errors.As(err, &pe) && pe.Code == "PDF_UNSUPPORTED" {
				unsupportedStreams++
				continue
			}
			return "", false, err
		}
		totalDecoded += len(decoded)
		if totalDecoded > maxPDFTotalDecoded {
			return "", false, newPDFError("PDF_TOO_LARGE", "decoded PDF streams exceed %d bytes", maxPDFTotalDecoded)
		}
		if len(decoded) == 0 {
			continue
		}
		if len(writer.buf) > 0 {
			writer.newline()
		}
		parser := pdfContentParser{data: decoded, w: writer}
		parser.run()
	}
	text := strings.TrimSpace(string(writer.buf))
	if text == "" && unsupportedStreams > 0 {
		return "", false, newPDFError("PDF_UNSUPPORTED", "PDF text streams use unsupported filters")
	}
	return text, writer.truncated, nil
}

type pdfObject struct {
	num         int
	dict        []byte
	hasStream   bool
	stream      []byte
	streamRange [2]int
}

var (
	pdfObjHeaderRe  = regexp.MustCompile(`([0-9]+)[ \t\r\n]+([0-9]+)[ \t\r\n]+obj\b`)
	pdfLengthRe     = regexp.MustCompile(`/Length[ \t\r\n]+([0-9]+)`)
	pdfSkipStreamRe = regexp.MustCompile(`/(Type|Subtype)[ \t\r\n]*/(XRef|ObjStm|Image|Metadata|EmbeddedFile|Font|FontDescriptor|Type1C|CIDFontType0C|OpenType|XML)\b|/Length[123]\b`)
)

func isPDFWhitespace(c byte) bool {
	switch c {
	case 0, 9, 10, 12, 13, 32:
		return true
	}
	return false
}

func isPDFDelimiter(c byte) bool {
	switch c {
	case '(', ')', '<', '>', '[', ']', '{', '}', '/', '%':
		return true
	}
	return false
}

func findStreamKeyword(data []byte, from, limit int) int {
	if limit > len(data) {
		limit = len(data)
	}
	idx := from
	for idx < limit {
		rel := bytes.Index(data[idx:limit], []byte("stream"))
		if rel < 0 {
			return -1
		}
		j := idx + rel
		if j+6 < len(data) && (data[j+6] == 10 || data[j+6] == 13) &&
			j > 0 && (isPDFWhitespace(data[j-1]) || data[j-1] == '>') {
			return j
		}
		idx = j + len("stream")
	}
	return -1
}

func pdfStreamLength(dict []byte) (int, bool) {
	loc := pdfLengthRe.FindSubmatchIndex(dict)
	if loc == nil {
		return 0, false
	}
	n, err := strconv.Atoi(string(dict[loc[2]:loc[3]]))
	if err != nil || n < 0 {
		return 0, false
	}
	return n, true
}

func scanPDFObjects(data []byte) []pdfObject {
	var objects []pdfObject
	pos := 0
	for pos < len(data) {
		loc := pdfObjHeaderRe.FindSubmatchIndex(data[pos:])
		if loc == nil {
			break
		}
		num, _ := strconv.Atoi(string(data[pos+loc[2] : pos+loc[3]]))
		contentStart := pos + loc[1]
		endobjRel := bytes.Index(data[contentStart:], []byte("endobj"))
		if endobjRel < 0 {
			break
		}
		endobjPos := contentStart + endobjRel
		streamPos := findStreamKeyword(data, contentStart, endobjPos)
		if streamPos < 0 {
			objects = append(objects, pdfObject{num: num, dict: data[contentStart:endobjPos]})
			pos = endobjPos + len("endobj")
			continue
		}
		dict := data[contentStart:streamPos]
		streamStart := streamPos + len("stream")
		if streamStart < len(data) && data[streamStart] == 13 {
			streamStart++
			if streamStart < len(data) && data[streamStart] == 10 {
				streamStart++
			}
		} else if streamStart < len(data) && data[streamStart] == 10 {
			streamStart++
		}
		streamEnd := -1
		endstreamPos := -1
		if n, ok := pdfStreamLength(dict); ok {
			cand := streamStart + n
			if cand >= streamStart && cand <= len(data) {
				k := cand
				for k < len(data) && isPDFWhitespace(data[k]) {
					k++
				}
				if bytes.HasPrefix(data[k:], []byte("endstream")) {
					streamEnd = cand
					endstreamPos = k
				}
			}
		}
		if streamEnd < 0 {
			rel := bytes.Index(data[streamStart:], []byte("endstream"))
			if rel >= 0 {
				endstreamPos = streamStart + rel
				streamEnd = endstreamPos
				if streamEnd > streamStart && data[streamEnd-1] == 10 {
					streamEnd--
					if streamEnd > streamStart && data[streamEnd-1] == 13 {
						streamEnd--
					}
				} else if streamEnd > streamStart && data[streamEnd-1] == 13 {
					streamEnd--
				}
			} else {
				streamEnd = len(data)
				endstreamPos = len(data)
			}
		}
		searchFrom := endstreamPos + len("endstream")
		if searchFrom > len(data) {
			searchFrom = len(data)
		}
		if rel := bytes.Index(data[searchFrom:], []byte("endobj")); rel >= 0 {
			pos = searchFrom + rel + len("endobj")
		} else {
			pos = len(data)
		}
		if streamEnd > len(data) {
			streamEnd = len(data)
		}
		if streamEnd < streamStart {
			streamEnd = streamStart
		}
		objects = append(objects, pdfObject{
			num:         num,
			dict:        dict,
			hasStream:   true,
			stream:      data[streamStart:streamEnd],
			streamRange: [2]int{streamStart, streamEnd},
		})
	}
	return objects
}

func pdfRangeHasEncrypt(data []byte) bool {
	const token = "/Encrypt"
	for i := 0; ; {
		rel := bytes.Index(data[i:], []byte(token))
		if rel < 0 {
			return false
		}
		j := i + rel
		end := j + len(token)
		if end == len(data) || isPDFWhitespace(data[end]) || isPDFDelimiter(data[end]) {
			return true
		}
		i = end
	}
}

func pdfHasEncrypt(data []byte, objects []pdfObject) bool {
	prev := 0
	for _, obj := range objects {
		if !obj.hasStream {
			continue
		}
		start, end := obj.streamRange[0], obj.streamRange[1]
		if start > prev && pdfRangeHasEncrypt(data[prev:start]) {
			return true
		}
		if end > prev {
			prev = end
		}
	}
	return prev < len(data) && pdfRangeHasEncrypt(data[prev:])
}

func isPDFTextStreamCandidate(dict []byte) bool {
	return !pdfSkipStreamRe.Match(dict)
}

func findPDFDictKey(dict []byte, key string) int {
	needle := []byte("/" + key)
	for i := 0; ; {
		rel := bytes.Index(dict[i:], needle)
		if rel < 0 {
			return -1
		}
		j := i + rel
		end := j + len(needle)
		if end == len(dict) || isPDFWhitespace(dict[end]) || isPDFDelimiter(dict[end]) {
			return j
		}
		i = end
	}
}

func skipPDFSpace(data []byte, pos int) int {
	for pos < len(data) {
		if isPDFWhitespace(data[pos]) {
			pos++
			continue
		}
		if data[pos] == '%' {
			for pos < len(data) && data[pos] != 10 && data[pos] != 13 {
				pos++
			}
			continue
		}
		break
	}
	return pos
}

func parsePDFNameAt(data []byte, pos int) (string, int, bool) {
	if pos >= len(data) || data[pos] != '/' {
		return "", pos, false
	}
	pos++
	start := pos
	for pos < len(data) && !isPDFWhitespace(data[pos]) && !isPDFDelimiter(data[pos]) {
		pos++
	}
	return string(data[start:pos]), pos, true
}

func pdfFilterNames(dict []byte) ([]string, bool) {
	idx := findPDFDictKey(dict, "Filter")
	if idx < 0 {
		return nil, false
	}
	pos := skipPDFSpace(dict, idx+len("/Filter"))
	if pos >= len(dict) {
		return nil, true
	}
	if dict[pos] == '/' {
		name, _, ok := parsePDFNameAt(dict, pos)
		if !ok {
			return nil, true
		}
		return []string{name}, true
	}
	if dict[pos] != '[' {
		return nil, true
	}
	pos++
	var names []string
	for pos < len(dict) {
		pos = skipPDFSpace(dict, pos)
		if pos >= len(dict) {
			break
		}
		if dict[pos] == ']' {
			break
		}
		if dict[pos] == '/' {
			name, next, ok := parsePDFNameAt(dict, pos)
			if ok {
				names = append(names, name)
				pos = next
				continue
			}
		}
		pos++
	}
	return names, true
}

func decodePDFStream(data []byte, filters []string, dict []byte) ([]byte, error) {
	out := data
	for _, f := range filters {
		switch f {
		case "FlateDecode", "Fl":
			zr, err := zlib.NewReader(bytes.NewReader(out))
			if err != nil {
				return nil, newPDFError("PDF_INVALID", "invalid FlateDecode stream: %v", err)
			}
			dec, readErr := io.ReadAll(io.LimitReader(zr, maxPDFDecodedStream+1))
			closeErr := zr.Close()
			if readErr != nil {
				return nil, newPDFError("PDF_INVALID", "invalid FlateDecode stream: %v", readErr)
			}
			if closeErr != nil {
				return nil, newPDFError("PDF_INVALID", "invalid FlateDecode stream: %v", closeErr)
			}
			if len(dec) > maxPDFDecodedStream {
				return nil, newPDFError("PDF_TOO_LARGE", "decoded PDF stream exceeds %d bytes", maxPDFDecodedStream)
			}
			out = dec
		case "ASCIIHexDecode", "AHx":
			dec, err := decodePDFASCIIHex(out)
			if err != nil {
				return nil, err
			}
			out = dec
		case "ASCII85Decode", "A85":
			dec, err := decodePDFASCII85(out)
			if err != nil {
				return nil, err
			}
			out = dec
		case "LZWDecode", "LZW":
			dec, err := decodePDFLZW(out, pdfLZWEarlyChange(dict))
			if err != nil {
				return nil, err
			}
			out = dec
		default:
			return nil, newPDFError("PDF_UNSUPPORTED", "unsupported PDF filter %q", f)
		}
	}
	return out, nil
}

func pdfLZWEarlyChange(dict []byte) bool {
	idx := findPDFDictKey(dict, "EarlyChange")
	if idx < 0 {
		return true
	}
	pos := skipPDFSpace(dict, idx+len("/EarlyChange"))
	start := pos
	for pos < len(dict) && dict[pos] >= '0' && dict[pos] <= '9' {
		pos++
	}
	if pos == start {
		return true
	}
	n, err := strconv.Atoi(string(dict[start:pos]))
	if err != nil {
		return true
	}
	return n != 0
}

// decodePDFLZW decodes the PDF/TIFF variant of LZW (MSB-first codes, clear code
// 256, EOD 257, 9-12 bit codes with early-change semantics).
func decodePDFLZW(data []byte, earlyChange bool) ([]byte, error) {
	const (
		clearCode = 256
		eodCode   = 257
		maxWidth  = 12
	)
	early := 0
	if earlyChange {
		early = 1
	}
	table := make([][]byte, 0, 4096)
	reset := func() {
		table = table[:0]
		for i := 0; i < 256; i++ {
			table = append(table, []byte{byte(i)})
		}
		// Slots 256 (clear) and 257 (EOD) are reserved, so new entries start at 258.
		table = append(table, nil, nil)
	}
	reset()
	nextCode := 258
	width := 9
	bitPos := 0
	totalBits := len(data) * 8
	readCode := func() (int, bool) {
		if bitPos+width > totalBits {
			return 0, false
		}
		code := 0
		for i := 0; i < width; i++ {
			bit := (data[(bitPos+i)/8] >> (7 - uint((bitPos+i)%8))) & 1
			code = (code << 1) | int(bit)
		}
		bitPos += width
		return code, true
	}
	var out bytes.Buffer
	var prev []byte
	for {
		code, ok := readCode()
		if !ok {
			break
		}
		if code == clearCode {
			reset()
			nextCode = 258
			width = 9
			prev = nil
			continue
		}
		if code == eodCode {
			break
		}
		var entry []byte
		switch {
		case code < len(table):
			entry = table[code]
		case code == len(table) && len(prev) > 0:
			entry = make([]byte, 0, len(prev)+1)
			entry = append(entry, prev...)
			entry = append(entry, prev[0])
		default:
			return nil, newPDFError("PDF_INVALID", "invalid LZWDecode code %d", code)
		}
		if out.Len()+len(entry) > maxPDFDecodedStream {
			return nil, newPDFError("PDF_TOO_LARGE", "decoded PDF stream exceeds %d bytes", maxPDFDecodedStream)
		}
		out.Write(entry)
		if len(prev) > 0 && len(table) < 4096 {
			seq := make([]byte, 0, len(prev)+1)
			seq = append(seq, prev...)
			seq = append(seq, entry[0])
			table = append(table, seq)
			nextCode++
			if width < maxWidth && nextCode+early >= (1<<width) {
				width++
			}
		}
		prev = entry
	}
	return out.Bytes(), nil
}

func hexNibble(c byte) int {
	switch {
	case c >= '0' && c <= '9':
		return int(c - '0')
	case c >= 'a' && c <= 'f':
		return int(c-'a') + 10
	case c >= 'A' && c <= 'F':
		return int(c-'A') + 10
	}
	return -1
}

func decodePDFASCIIHex(src []byte) ([]byte, error) {
	out := make([]byte, 0, len(src)/2)
	hi := -1
	for _, c := range src {
		if isPDFWhitespace(c) {
			continue
		}
		if c == '>' {
			break
		}
		v := hexNibble(c)
		if v < 0 {
			return nil, newPDFError("PDF_INVALID", "invalid ASCIIHexDecode stream")
		}
		if hi < 0 {
			hi = v
		} else {
			out = append(out, byte(hi<<4|v))
			hi = -1
		}
	}
	if hi >= 0 {
		out = append(out, byte(hi<<4))
	}
	return out, nil
}

func decodePDFASCII85(src []byte) ([]byte, error) {
	s := bytes.TrimSpace(src)
	if bytes.HasPrefix(s, []byte("<~")) {
		s = s[2:]
	}
	if idx := bytes.LastIndex(s, []byte("~>")); idx >= 0 {
		s = s[:idx]
	} else {
		s = bytes.TrimRight(s, "~ \t\n\f\v")
	}
	cleaned := make([]byte, 0, len(s))
	for _, c := range s {
		if !isPDFWhitespace(c) {
			cleaned = append(cleaned, c)
		}
	}
	dst := make([]byte, len(cleaned))
	n, _, err := ascii85.Decode(dst, cleaned, true)
	if err != nil {
		return nil, newPDFError("PDF_INVALID", "invalid ASCII85Decode stream: %v", err)
	}
	return dst[:n], nil
}

type pdfTextWriter struct {
	buf       []byte
	truncated bool
	max       int
}

func (w *pdfTextWriter) writeString(s string) {
	if s == "" {
		return
	}
	if w.max <= 0 {
		w.max = MaxPDFTextBytes - len(pdfTruncatedMarker)
	}
	if len(w.buf) >= w.max {
		w.truncated = true
		return
	}
	if len(w.buf)+len(s) <= w.max {
		w.buf = append(w.buf, s...)
		return
	}
	rem := w.max - len(w.buf)
	for rem > 0 && rem < len(s) && !utf8.RuneStart(s[rem]) {
		rem--
	}
	if rem > len(s) {
		rem = len(s)
	}
	w.buf = append(w.buf, s[:rem]...)
	w.truncated = true
}

func (w *pdfTextWriter) space() {
	if len(w.buf) == 0 || len(w.buf) >= w.max {
		return
	}
	switch w.buf[len(w.buf)-1] {
	case ' ', 10, 9, 13:
		return
	}
	w.buf = append(w.buf, ' ')
}

func (w *pdfTextWriter) newline() {
	for len(w.buf) > 0 && (w.buf[len(w.buf)-1] == ' ' || w.buf[len(w.buf)-1] == 9) {
		w.buf = w.buf[:len(w.buf)-1]
	}
	if len(w.buf) == 0 || len(w.buf) >= w.max || w.buf[len(w.buf)-1] == 10 {
		return
	}
	w.buf = append(w.buf, 10)
}

type pdfValue struct {
	kind byte // 's' string, 'n' number, 'a' array, 'N' name
	str  []byte
	num  float64
	arr  []pdfValue
}

type pdfContentParser struct {
	data   []byte
	pos    int
	w      *pdfTextWriter
	ops    []pdfValue
	inText bool
}

func (p *pdfContentParser) run() {
	for p.pos < len(p.data) {
		p.skipSpace()
		if p.pos >= len(p.data) {
			break
		}
		c := p.data[p.pos]
		switch {
		case c == '(':
			if s, ok := p.parseLiteralString(); ok {
				p.ops = append(p.ops, pdfValue{kind: 's', str: s})
			}
		case c == '<':
			if p.pos+1 < len(p.data) && p.data[p.pos+1] == '<' {
				p.skipDict()
				continue
			}
			if s, ok := p.parseHexString(); ok {
				p.ops = append(p.ops, pdfValue{kind: 's', str: s})
			}
		case c == '[':
			p.pos++
			arr := p.parseArray()
			p.ops = append(p.ops, pdfValue{kind: 'a', arr: arr})
		case c == '/':
			_, next, _ := parsePDFNameAt(p.data, p.pos)
			p.pos = next
			p.ops = append(p.ops, pdfValue{kind: 'N'})
		case c == ']' || c == '>' || c == ')' || c == '}' || c == '{':
			p.pos++
		case c == '%':
			p.skipComment()
		case isPDFNumberStart(c):
			if n, ok := p.parseNumber(); ok {
				p.ops = append(p.ops, pdfValue{kind: 'n', num: n})
			}
		default:
			op := p.parseWord()
			if op == "" {
				p.pos++
				continue
			}
			switch op {
			case "BI":
				p.skipInlineImage()
				p.ops = p.ops[:0]
			case "BT":
				p.w.newline()
				p.inText = true
				p.ops = p.ops[:0]
			case "ET":
				p.inText = false
				p.ops = p.ops[:0]
			default:
				if p.inText {
					p.applyOperator(op)
				}
				p.ops = p.ops[:0]
			}
		}
	}
}

func (p *pdfContentParser) skipSpace() {
	for p.pos < len(p.data) {
		if isPDFWhitespace(p.data[p.pos]) {
			p.pos++
			continue
		}
		if p.data[p.pos] == '%' {
			p.skipComment()
			continue
		}
		break
	}
}

func (p *pdfContentParser) skipComment() {
	for p.pos < len(p.data) && p.data[p.pos] != 10 && p.data[p.pos] != 13 {
		p.pos++
	}
}

func (p *pdfContentParser) skipDict() {
	depth := 0
	for p.pos < len(p.data) {
		c := p.data[p.pos]
		switch {
		case c == '%':
			p.skipComment()
		case c == '(':
			_, _ = p.parseLiteralString()
		case c == '<' && p.pos+1 < len(p.data) && p.data[p.pos+1] == '<':
			depth++
			p.pos += 2
		case c == '>' && p.pos+1 < len(p.data) && p.data[p.pos+1] == '>':
			depth--
			p.pos += 2
			if depth <= 0 {
				return
			}
		default:
			p.pos++
		}
	}
}

func (p *pdfContentParser) parseLiteralString() ([]byte, bool) {
	if p.pos >= len(p.data) || p.data[p.pos] != '(' {
		return nil, false
	}
	p.pos++
	depth := 1
	var out []byte
	for p.pos < len(p.data) {
		c := p.data[p.pos]
		p.pos++
		switch c {
		case 92:
			if p.pos >= len(p.data) {
				break
			}
			e := p.data[p.pos]
			p.pos++
			switch e {
			case 'n':
				out = append(out, 10)
			case 'r':
				out = append(out, 13)
			case 't':
				out = append(out, 9)
			case 'b':
				out = append(out, 8)
			case 'f':
				out = append(out, 12)
			case '(', ')', 92:
				out = append(out, e)
			case 13:
				if p.pos < len(p.data) && p.data[p.pos] == 10 {
					p.pos++
				}
			case 10:
				// Line continuation: drop the escaped newline.
			default:
				if e >= '0' && e <= '7' {
					val := int(e - '0')
					for k := 0; k < 2 && p.pos < len(p.data) && p.data[p.pos] >= '0' && p.data[p.pos] <= '7'; k++ {
						val = val*8 + int(p.data[p.pos]-'0')
						p.pos++
					}
					out = append(out, byte(val&0xff))
				} else {
					out = append(out, e)
				}
			}
		case '(':
			depth++
			out = append(out, c)
		case ')':
			depth--
			if depth == 0 {
				return out, true
			}
			out = append(out, c)
		case 13:
			if p.pos < len(p.data) && p.data[p.pos] == 10 {
				p.pos++
			}
			out = append(out, 10)
		case 10:
			out = append(out, 10)
		default:
			out = append(out, c)
		}
	}
	return out, false
}

func (p *pdfContentParser) parseHexString() ([]byte, bool) {
	if p.pos >= len(p.data) || p.data[p.pos] != '<' {
		return nil, false
	}
	p.pos++
	var out []byte
	hi := -1
	for p.pos < len(p.data) {
		c := p.data[p.pos]
		p.pos++
		if c == '>' {
			if hi >= 0 {
				out = append(out, byte(hi<<4))
			}
			return out, true
		}
		if isPDFWhitespace(c) {
			continue
		}
		v := hexNibble(c)
		if v < 0 {
			continue
		}
		if hi < 0 {
			hi = v
		} else {
			out = append(out, byte(hi<<4|v))
			hi = -1
		}
	}
	return out, false
}

func (p *pdfContentParser) parseArray() []pdfValue {
	var arr []pdfValue
	for p.pos < len(p.data) {
		p.skipSpace()
		if p.pos >= len(p.data) {
			break
		}
		c := p.data[p.pos]
		if c == ']' {
			p.pos++
			break
		}
		switch {
		case c == '(':
			if s, ok := p.parseLiteralString(); ok {
				arr = append(arr, pdfValue{kind: 's', str: s})
			}
		case c == '<':
			if p.pos+1 < len(p.data) && p.data[p.pos+1] == '<' {
				p.skipDict()
				continue
			}
			if s, ok := p.parseHexString(); ok {
				arr = append(arr, pdfValue{kind: 's', str: s})
			}
		case c == '[':
			p.pos++
			arr = append(arr, pdfValue{kind: 'a', arr: p.parseArray()})
		case c == '/':
			_, next, _ := parsePDFNameAt(p.data, p.pos)
			p.pos = next
			arr = append(arr, pdfValue{kind: 'N'})
		case c == '%':
			p.skipComment()
		case isPDFNumberStart(c):
			if n, ok := p.parseNumber(); ok {
				arr = append(arr, pdfValue{kind: 'n', num: n})
			}
		default:
			word := p.parseWord()
			if word == "" {
				p.pos++
			}
		}
	}
	return arr
}

func isPDFNumberStart(c byte) bool {
	return (c >= '0' && c <= '9') || c == '.' || c == '+' || c == '-'
}

func (p *pdfContentParser) parseNumber() (float64, bool) {
	start := p.pos
	for p.pos < len(p.data) {
		c := p.data[p.pos]
		if (c >= '0' && c <= '9') || c == '.' || c == '+' || c == '-' {
			p.pos++
			continue
		}
		break
	}
	if p.pos == start {
		return 0, false
	}
	f, err := strconv.ParseFloat(string(p.data[start:p.pos]), 64)
	return f, err == nil
}

func (p *pdfContentParser) parseWord() string {
	start := p.pos
	for p.pos < len(p.data) && !isPDFWhitespace(p.data[p.pos]) && !isPDFDelimiter(p.data[p.pos]) {
		p.pos++
	}
	return string(p.data[start:p.pos])
}

func (p *pdfContentParser) skipInlineImage() {
	rel := bytes.Index(p.data[p.pos:], []byte("ID"))
	if rel < 0 {
		p.pos = len(p.data)
		return
	}
	p.pos += rel + len("ID")
	for p.pos+2 <= len(p.data) {
		if p.data[p.pos] == 'E' && p.data[p.pos+1] == 'I' &&
			(p.pos == 0 || isPDFWhitespace(p.data[p.pos-1])) &&
			(p.pos+2 == len(p.data) || isPDFWhitespace(p.data[p.pos+2]) || isPDFDelimiter(p.data[p.pos+2])) {
			p.pos += 2
			return
		}
		p.pos++
	}
	p.pos = len(p.data)
}

func (p *pdfContentParser) applyOperator(op string) {
	switch op {
	case "Tj":
		if s, ok := lastPDFString(p.ops); ok {
			p.w.writeString(decodePDFTextString(s))
		}
	case "TJ":
		if len(p.ops) > 0 && p.ops[len(p.ops)-1].kind == 'a' {
			for _, item := range p.ops[len(p.ops)-1].arr {
				switch item.kind {
				case 's':
					p.w.writeString(decodePDFTextString(item.str))
				case 'n':
					if item.num <= pdfMinTJSpace {
						p.w.space()
					}
				}
			}
		}
	case "'":
		p.w.newline()
		if s, ok := lastPDFString(p.ops); ok {
			p.w.writeString(decodePDFTextString(s))
		}
	case string(rune(34)):
		p.w.newline()
		if s, ok := lastPDFString(p.ops); ok {
			p.w.writeString(decodePDFTextString(s))
		}
	case "T*":
		p.w.newline()
	case "Td", "TD":
		if len(p.ops) >= 2 {
			tx := p.ops[len(p.ops)-2]
			ty := p.ops[len(p.ops)-1]
			if tx.kind == 'n' && ty.kind == 'n' {
				if ty.num != 0 {
					p.w.newline()
				} else if tx.num > 0.5 {
					p.w.space()
				}
			}
		}
	case "Tm":
		p.w.newline()
	}
}

func lastPDFString(ops []pdfValue) ([]byte, bool) {
	if len(ops) == 0 {
		return nil, false
	}
	last := ops[len(ops)-1]
	if last.kind != 's' {
		return nil, false
	}
	return last.str, true
}

var pdfDocEncodingTable = map[byte]rune{
	0x18: '˘', 0x19: 'ˇ', 0x1a: 'ˆ', 0x1b: '˙',
	0x1c: '˝', 0x1d: '˛', 0x1e: '˚', 0x1f: '˜',
	0x80: '•', 0x81: '†', 0x82: '‡', 0x83: '…',
	0x84: '—', 0x85: '–', 0x86: 'ƒ', 0x87: '⁄',
	0x88: '‹', 0x89: '›', 0x8a: '−', 0x8b: '‰',
	0x8c: '„', 0x8d: '“', 0x8e: '”', 0x8f: '‘',
	0x90: '’', 0x91: '‚', 0x92: '™', 0x93: 'ﬁ',
	0x94: 'ﬂ', 0x95: 'Ł', 0x96: 'Œ', 0x97: 'Š',
	0x98: 'Ÿ', 0x99: 'Ž', 0x9a: 'ı', 0x9b: 'ł',
	0x9c: 'œ', 0x9d: 'š', 0x9e: 'ž', 0x9f: '�',
	0xa0: '€', 0xad: '�',
}

func decodePDFTextString(b []byte) string {
	if len(b) >= 2 && b[0] == 0xfe && b[1] == 0xff {
		units := make([]uint16, 0, (len(b)-2)/2)
		for i := 2; i+1 < len(b); i += 2 {
			units = append(units, uint16(b[i])<<8|uint16(b[i+1]))
		}
		return string(utf16.Decode(units))
	}
	if len(b) >= 3 && b[0] == 0xef && b[1] == 0xbb && b[2] == 0xbf {
		return strings.ToValidUTF8(string(b[3:]), "�")
	}
	var sb strings.Builder
	sb.Grow(len(b))
	for _, c := range b {
		if r, ok := pdfDocEncodingTable[c]; ok {
			sb.WriteRune(r)
		} else {
			sb.WriteRune(rune(c))
		}
	}
	return sb.String()
}
