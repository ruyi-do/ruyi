// Package scheduler implements the host-side scheduled task store and cron
// expression evaluation used by the HTTP scheduler API.
package scheduler

import (
	"fmt"
	"strconv"
	"strings"
	"time"
)

const maxSearchYears = 5

// Cron is a parsed standard five-field cron expression
// (minute hour day-of-month month day-of-week).
type Cron struct {
	expr    string
	minute  uint64
	hour    uint64
	dom     uint64
	month   uint64
	dow     uint64
	domStar bool
	dowStar bool
}

// ParseCron parses a standard five-field cron expression:
// minute (0-59), hour (0-23), day-of-month (1-31), month (1-12) and
// day-of-week (0-7, where both 0 and 7 mean Sunday). Fields support "*",
// "*/n", "a", "a-b", "a-b/n", "a/n" and comma-separated lists.
func ParseCron(expr string) (*Cron, error) {
	fields := strings.Fields(expr)
	if len(fields) != 5 {
		return nil, fmt.Errorf("cron expression must have 5 fields, got %d", len(fields))
	}
	c := &Cron{expr: expr}
	var err error
	if c.minute, err = parseField(fields[0], 0, 59, false); err != nil {
		return nil, fmt.Errorf("minute %q: %w", fields[0], err)
	}
	if c.hour, err = parseField(fields[1], 0, 23, false); err != nil {
		return nil, fmt.Errorf("hour %q: %w", fields[1], err)
	}
	if c.dom, err = parseField(fields[2], 1, 31, false); err != nil {
		return nil, fmt.Errorf("day-of-month %q: %w", fields[2], err)
	}
	if c.month, err = parseField(fields[3], 1, 12, false); err != nil {
		return nil, fmt.Errorf("month %q: %w", fields[3], err)
	}
	if c.dow, err = parseField(fields[4], 0, 7, true); err != nil {
		return nil, fmt.Errorf("day-of-week %q: %w", fields[4], err)
	}
	c.domStar = strings.HasPrefix(fields[2], "*")
	c.dowStar = strings.HasPrefix(fields[4], "*")
	return c, nil
}

// ValidateCron reports whether expr is a valid five-field cron expression.
func ValidateCron(expr string) error {
	_, err := ParseCron(expr)
	return err
}

func parseField(field string, min, max int, sundayWrap bool) (uint64, error) {
	if field == "" {
		return 0, fmt.Errorf("empty field")
	}
	var bits uint64
	for _, part := range strings.Split(field, ",") {
		part = strings.TrimSpace(part)
		if part == "" {
			return 0, fmt.Errorf("empty list item")
		}
		rangePart := part
		step := 1
		if idx := strings.Index(part, "/"); idx >= 0 {
			rangePart = part[:idx]
			stepStr := part[idx+1:]
			if stepStr == "" {
				return 0, fmt.Errorf("missing step")
			}
			n, err := strconv.Atoi(stepStr)
			if err != nil || n <= 0 {
				return 0, fmt.Errorf("invalid step %q", stepStr)
			}
			step = n
		}
		var start, end int
		switch {
		case rangePart == "*":
			start, end = min, max
		case strings.Contains(rangePart, "-"):
			bounds := strings.SplitN(rangePart, "-", 2)
			a, err := strconv.Atoi(bounds[0])
			if err != nil {
				return 0, fmt.Errorf("invalid range start %q", bounds[0])
			}
			b, err := strconv.Atoi(bounds[1])
			if err != nil {
				return 0, fmt.Errorf("invalid range end %q", bounds[1])
			}
			if a < min || a > max || b < min || b > max {
				return 0, fmt.Errorf("value out of range %d-%d", min, max)
			}
			if a > b {
				return 0, fmt.Errorf("range start %d is after end %d", a, b)
			}
			start, end = a, b
		default:
			v, err := strconv.Atoi(rangePart)
			if err != nil {
				return 0, fmt.Errorf("invalid value %q", rangePart)
			}
			if v < min || v > max {
				return 0, fmt.Errorf("value %d out of range %d-%d", v, min, max)
			}
			start, end = v, v
			if strings.Contains(part, "/") {
				end = max
			}
		}
		for v := start; v <= end; v += step {
			bit := v
			if sundayWrap && bit == 7 {
				bit = 0
			}
			bits |= 1 << uint(bit)
		}
	}
	if bits == 0 {
		return 0, fmt.Errorf("field matches no values")
	}
	return bits, nil
}

func (c *Cron) dayMatches(t time.Time) bool {
	domMatch := c.dom&(1<<uint(t.Day())) != 0
	dowMatch := c.dow&(1<<uint(t.Weekday())) != 0
	// Standard Vixie cron semantics: when both day fields are restricted, a
	// day matches if either field matches; when one starts with "*", both
	// must match (so the wildcard field does not widen the other).
	if c.domStar || c.dowStar {
		return domMatch && dowMatch
	}
	return domMatch || dowMatch
}

// Next returns the first time strictly after the given time that matches the
// cron expression, evaluated in the host local timezone (time.Local). It
// searches at most five years ahead and returns an error when no matching
// time exists (for example February 31st).
func (c *Cron) Next(after time.Time) (time.Time, error) {
	return c.NextIn(after, time.Local)
}

// NextIn returns the first time strictly after the given time that matches
// the cron expression, evaluated in loc (time.Local when loc is nil). It
// searches at most five years ahead and returns an error when no matching
// time exists (for example February 31st).
func (c *Cron) NextIn(after time.Time, loc *time.Location) (time.Time, error) {
	if loc == nil {
		loc = time.Local
	}
	local := after.In(loc)
	t := time.Date(local.Year(), local.Month(), local.Day(), local.Hour(), local.Minute(), 0, 0, loc).Add(time.Minute)
	limit := local.AddDate(maxSearchYears, 0, 0)
	advance := func(next time.Time) {
		if next.After(t) {
			t = next
		} else {
			// Wall-clock targets inside a DST gap can resolve to an earlier
			// instant; always make strictly forward progress.
			t = t.Add(time.Hour)
		}
	}
	for !t.After(limit) {
		if c.month&(1<<uint(t.Month())) == 0 {
			advance(time.Date(t.Year(), t.Month()+1, 1, 0, 0, 0, 0, loc))
			continue
		}
		if !c.dayMatches(t) {
			advance(time.Date(t.Year(), t.Month(), t.Day()+1, 0, 0, 0, 0, loc))
			continue
		}
		if c.hour&(1<<uint(t.Hour())) == 0 {
			advance(time.Date(t.Year(), t.Month(), t.Day(), t.Hour()+1, 0, 0, 0, loc))
			continue
		}
		if c.minute&(1<<uint(t.Minute())) == 0 {
			t = t.Add(time.Minute)
			continue
		}
		return t, nil
	}
	return time.Time{}, fmt.Errorf("cron expression %q has no matching time within %d years", c.expr, maxSearchYears)
}
