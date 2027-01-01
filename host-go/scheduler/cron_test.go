package scheduler

import (
	"errors"
	"testing"
	"time"
)

func mustParseCron(t *testing.T, expr string) *Cron {
	t.Helper()
	c, err := ParseCron(expr)
	if err != nil {
		t.Fatalf("ParseCron(%q): %v", expr, err)
	}
	return c
}

func TestCronNext(t *testing.T) {
	// 2026-01-05 10:07:30 local time is a Monday.
	base := time.Date(2026, 1, 5, 10, 7, 30, 0, time.Local)
	cases := []struct {
		name  string
		expr  string
		after time.Time
		want  time.Time
	}{
		{"every-minute", "* * * * *", base, time.Date(2026, 1, 5, 10, 8, 0, 0, time.Local)},
		{"step-5-minutes", "*/5 * * * *", base, time.Date(2026, 1, 5, 10, 10, 0, 0, time.Local)},
		{"specific-minute", "7 * * * *", base, time.Date(2026, 1, 5, 11, 7, 0, 0, time.Local)},
		{"specific-time", "30 9 * * *", base, time.Date(2026, 1, 6, 9, 30, 0, 0, time.Local)},
		{"range-and-list", "0 8-10,14 * * *", base, time.Date(2026, 1, 5, 14, 0, 0, 0, time.Local)},
		{"range-step", "0 0 1-10/3 * *", base, time.Date(2026, 1, 7, 0, 0, 0, 0, time.Local)},
		{"value-step", "10/15 * * * *", base, time.Date(2026, 1, 5, 10, 10, 0, 0, time.Local)},
		{"weekday-monday", "0 9 * * 1", base, time.Date(2026, 1, 12, 9, 0, 0, 0, time.Local)},
		{"weekday-sunday-zero", "0 9 * * 0", base, time.Date(2026, 1, 11, 9, 0, 0, 0, time.Local)},
		{"weekday-sunday-seven", "0 9 * * 7", base, time.Date(2026, 1, 11, 9, 0, 0, 0, time.Local)},
		{"dom-or-dow", "0 9 15 * 1", base, time.Date(2026, 1, 12, 9, 0, 0, 0, time.Local)},
		{"dom-only", "0 9 15 * *", base, time.Date(2026, 1, 15, 9, 0, 0, 0, time.Local)},
		{"month-field", "0 0 1 3 *", base, time.Date(2026, 3, 1, 0, 0, 0, 0, time.Local)},
		{"list-dow", "0 9 * * 1,5", base, time.Date(2026, 1, 9, 9, 0, 0, 0, time.Local)},
		{"exact-next-minute-when-aligned", "* * * * *", time.Date(2026, 1, 5, 10, 8, 0, 0, time.Local), time.Date(2026, 1, 5, 10, 9, 0, 0, time.Local)},
		{"leap-day-within-bound", "0 0 29 2 *", base, time.Date(2028, 2, 29, 0, 0, 0, 0, time.Local)},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			c := mustParseCron(t, tc.expr)
			got, err := c.Next(tc.after)
			if err != nil {
				t.Fatalf("Next(%v): %v", tc.after, err)
			}
			if !got.Equal(tc.want) {
				t.Fatalf("Next(%v) = %v, want %v", tc.after, got, tc.want)
			}
		})
	}
}

func TestCronNextNoMatchWithinBound(t *testing.T) {
	c := mustParseCron(t, "0 0 31 2 *")
	start := time.Now()
	if got, err := c.Next(time.Date(2026, 1, 5, 10, 0, 0, 0, time.Local)); err == nil {
		t.Fatalf("expected error for impossible date, got %v", got)
	}
	if elapsed := time.Since(start); elapsed > 2*time.Second {
		t.Fatalf("Next search took too long: %v", elapsed)
	}
}

func TestCronNextInTimezone(t *testing.T) {
	ny, err := time.LoadLocation("America/New_York")
	if err != nil {
		t.Fatalf("load America/New_York: %v", err)
	}
	tokyo, err := time.LoadLocation("Asia/Tokyo")
	if err != nil {
		t.Fatalf("load Asia/Tokyo: %v", err)
	}
	c := mustParseCron(t, "0 9 * * *")
	// Monday 2026-01-05 12:00 UTC is 07:00 in New York.
	after := time.Date(2026, 1, 5, 12, 0, 0, 0, time.UTC)

	got, err := c.NextIn(after, ny)
	if err != nil {
		t.Fatalf("NextIn(New_York): %v", err)
	}
	want := time.Date(2026, 1, 5, 9, 0, 0, 0, ny)
	if !got.Equal(want) {
		t.Fatalf("New_York next = %v, want %v", got, want)
	}

	got, err = c.NextIn(after, tokyo)
	if err != nil {
		t.Fatalf("NextIn(Tokyo): %v", err)
	}
	want = time.Date(2026, 1, 6, 9, 0, 0, 0, tokyo)
	if !got.Equal(want) {
		t.Fatalf("Tokyo next = %v, want %v", got, want)
	}

	// 2026-03-08 02:00 America/New_York jumps to 03:00 EDT: 09:00 is UTC-4.
	afterDST := time.Date(2026, 3, 7, 15, 0, 0, 0, time.UTC)
	got, err = c.NextIn(afterDST, ny)
	if err != nil {
		t.Fatalf("NextIn(New_York DST): %v", err)
	}
	want = time.Date(2026, 3, 8, 9, 0, 0, 0, ny)
	if !got.Equal(want) || got.UTC().Hour() != 13 {
		t.Fatalf("New_York DST next = %v, want %v (13:00 UTC)", got.UTC(), want.UTC())
	}

	got, err = c.NextIn(after, nil)
	if err != nil {
		t.Fatalf("NextIn(nil): %v", err)
	}
	want, err = c.Next(after)
	if err != nil {
		t.Fatalf("Next: %v", err)
	}
	if !got.Equal(want) {
		t.Fatalf("NextIn(nil) = %v, want Next = %v", got, want)
	}
}

func TestScheduleLocation(t *testing.T) {
	loc, err := ScheduleLocation("")
	if err != nil || loc != time.Local {
		t.Fatalf("empty location = %v, %v; want time.Local", loc, err)
	}
	loc, err = ScheduleLocation(" Asia/Shanghai ")
	if err != nil || loc.String() != "Asia/Shanghai" {
		t.Fatalf("Asia/Shanghai location = %v, %v", loc, err)
	}
	if _, err := ScheduleLocation("Mars/Olympus"); !errors.Is(err, ErrInvalid) {
		t.Fatalf("invalid timezone error = %v, want ErrInvalid", err)
	}
}

func TestParseCronInvalid(t *testing.T) {
	for _, expr := range []string{
		"",
		"* * * *",
		"* * * * * *",
		"60 * * * *",
		"* 24 * * *",
		"* * 0 * *",
		"* * 32 * *",
		"* * * 13 *",
		"* * * 0 *",
		"* * * * 8",
		"*/0 * * * *",
		"5-1 * * * *",
		"a * * * *",
		"1,,2 * * * *",
		"1/ * * * *",
		"* * * * 1-",
		"-1 * * * *",
		"1-2-3 * * * *",
	} {
		if _, err := ParseCron(expr); err == nil {
			t.Errorf("ParseCron(%q) succeeded, want error", expr)
		}
	}
}
