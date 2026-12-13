package main

import (
	"bytes"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

func TestTidy(t *testing.T) {
	tests := []struct {
		name   string
		in     string
		tokens []string
		want   string
	}{
		{
			name:   "strips prefix and its separator",
			in:     "SANET.ST-report_final.pdf",
			tokens: []string{"SANET.ST"},
			want:   "report final.pdf",
		},
		{
			name:   "strip is case-insensitive",
			in:     "Sanet.st_report__final.pdf",
			tokens: []string{"SANET.ST"},
			want:   "report final.pdf",
		},
		{
			name: "underscores become spaces",
			in:   "my_report_final.pdf",
			want: "my report final.pdf",
		},
		{
			name: "collapses and trims spaces",
			in:   "  my__report  .pdf",
			want: "my report .pdf",
		},
		{
			name: "leaves tidy names alone",
			in:   "README.md",
			want: "README.md",
		},
		{
			name:   "needs a separator after the token",
			in:     "SANET.STreport.pdf",
			tokens: []string{"SANET.ST"},
			want:   "SANET.STreport.pdf",
		},
		{
			name:   "empty token list changes only underscores and spaces",
			in:     "sanet.st_report.pdf",
			tokens: nil,
			want:   "sanet.st report.pdf",
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			t.Parallel()
			if got := newTidier(tt.tokens).tidy(tt.in); got != tt.want {
				t.Fatalf("tidy(%q) = %q, want %q", tt.in, got, tt.want)
			}
		})
	}
}

func TestParseTokens(t *testing.T) {
	t.Parallel()

	got := parseTokens(" SANET.ST , , bill ,,foo ")
	want := []string{"SANET.ST", "bill", "foo"}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("parseTokens() = %q, want %q", got, want)
	}

	if got := parseTokens(" , "); len(got) != 0 {
		t.Fatalf("parseTokens() = %q, want no tokens", got)
	}
}

func TestValidName(t *testing.T) {
	t.Parallel()

	for _, name := range []string{"", ".", "..", "a/b", "a" + string(filepath.Separator) + "b"} {
		if validName(name) {
			t.Errorf("validName(%q) = true, want false", name)
		}
	}

	for _, name := range []string{"report final.pdf", "..hidden", "a-b_c"} {
		if !validName(name) {
			t.Errorf("validName(%q) = false, want true", name)
		}
	}
}

func TestPlanRenames(t *testing.T) {
	t.Parallel()

	dir := t.TempDir()
	writeFile(t, dir, "SANET.ST-report_one.pdf")
	writeFile(t, dir, "plain.txt")
	writeFile(t, dir, ".hidden_file")
	writeFile(t, dir, "sub_dir/nested_file.txt")
	if err := os.Symlink("plain.txt", filepath.Join(dir, "link_file")); err != nil {
		t.Fatal(err)
	}

	p, err := planRenames(dir, []string{"SANET.ST"})
	if err != nil {
		t.Fatal(err)
	}

	want := []rename{{from: "SANET.ST-report_one.pdf", to: "report one.pdf"}}
	if !reflect.DeepEqual(p.renames, want) {
		t.Fatalf("renames = %#v, want %#v", p.renames, want)
	}
	if len(p.skips) != 0 {
		t.Fatalf("skips = %#v, want none", p.skips)
	}
}

func TestPlanRenamesNeverOverwrites(t *testing.T) {
	t.Parallel()

	dir := t.TempDir()
	writeFile(t, dir, "a_b.txt")
	writeFile(t, dir, "a b.txt")

	p, err := planRenames(dir, nil)
	if err != nil {
		t.Fatal(err)
	}

	if len(p.renames) != 0 {
		t.Fatalf("renames = %#v, want none", p.renames)
	}
	if len(p.skips) != 1 || !strings.Contains(p.skips[0].reason, "already exists") {
		t.Fatalf("skips = %#v, want one existing-target skip", p.skips)
	}
}

func TestPlanRenamesRejectsDuplicateTargets(t *testing.T) {
	t.Parallel()

	dir := t.TempDir()
	writeFile(t, dir, "x  y.txt")
	writeFile(t, dir, "x_y.txt")

	p, err := planRenames(dir, nil)
	if err != nil {
		t.Fatal(err)
	}

	if len(p.renames) != 1 || p.renames[0].to != "x y.txt" {
		t.Fatalf("renames = %#v, want one rename to %q", p.renames, "x y.txt")
	}
	if len(p.skips) != 1 || !strings.Contains(p.skips[0].reason, "also the target of") {
		t.Fatalf("skips = %#v, want one duplicate-target skip", p.skips)
	}
}

func TestPlanRenamesRejectsUnusableTargets(t *testing.T) {
	t.Parallel()

	dir := t.TempDir()
	writeFile(t, dir, "___")

	p, err := planRenames(dir, nil)
	if err != nil {
		t.Fatal(err)
	}

	if len(p.renames) != 0 {
		t.Fatalf("renames = %#v, want none", p.renames)
	}
	if len(p.skips) != 1 || !strings.Contains(p.skips[0].reason, "unusable name") {
		t.Fatalf("skips = %#v, want one unusable-name skip", p.skips)
	}
}

func TestRunDryRun(t *testing.T) {
	t.Parallel()

	dir := t.TempDir()
	writeFile(t, dir, "a_b.txt")

	var stdout, stderr bytes.Buffer
	if code := run([]string{"-n", dir}, &stdout, &stderr); code != 0 {
		t.Fatalf("run() = %d, want 0; stderr: %s", code, stderr.String())
	}

	if _, err := os.Stat(filepath.Join(dir, "a_b.txt")); err != nil {
		t.Fatalf("source file changed during a dry run: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dir, "a b.txt")); !errors.Is(err, fs.ErrNotExist) {
		t.Fatalf("target file created during a dry run: %v", err)
	}
	if !strings.Contains(stdout.String(), "would rename: a_b.txt -> a b.txt") {
		t.Fatalf("stdout = %q, want the planned rename", stdout.String())
	}
	if !strings.Contains(stdout.String(), "dry run: 1 would be renamed, 0 skipped.") {
		t.Fatalf("stdout = %q, want the dry-run summary", stdout.String())
	}
}

func TestRunRenames(t *testing.T) {
	t.Parallel()

	dir := t.TempDir()
	writeFile(t, dir, "SANET.ST-report_final.pdf")

	var stdout, stderr bytes.Buffer
	if code := run([]string{"-strip", "SANET.ST", dir}, &stdout, &stderr); code != 0 {
		t.Fatalf("run() = %d, want 0; stderr: %s", code, stderr.String())
	}

	if _, err := os.Stat(filepath.Join(dir, "report final.pdf")); err != nil {
		t.Fatalf("target file missing: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dir, "SANET.ST-report_final.pdf")); !errors.Is(err, fs.ErrNotExist) {
		t.Fatalf("source file still exists: %v", err)
	}
	if !strings.Contains(stdout.String(), "renamed: SANET.ST-report_final.pdf -> report final.pdf") {
		t.Fatalf("stdout = %q, want the completed rename", stdout.String())
	}
	if !strings.Contains(stdout.String(), "renamed 1, skipped 0.") {
		t.Fatalf("stdout = %q, want the summary", stdout.String())
	}
}

func TestRunReportsSkips(t *testing.T) {
	t.Parallel()

	dir := t.TempDir()
	writeFile(t, dir, "___")

	var stdout, stderr bytes.Buffer
	if code := run([]string{dir}, &stdout, &stderr); code != 0 {
		t.Fatalf("run() = %d, want 0; stderr: %s", code, stderr.String())
	}

	if !strings.Contains(stderr.String(), "unusable name") {
		t.Fatalf("stderr = %q, want the skip reason", stderr.String())
	}
	if !strings.Contains(stdout.String(), "renamed 0, skipped 1.") {
		t.Fatalf("stdout = %q, want the summary", stdout.String())
	}
}

func TestRunUsage(t *testing.T) {
	t.Parallel()

	tests := []struct {
		name string
		args []string
		code int
		want string
	}{
		{name: "help", args: []string{"-h"}, code: 0, want: "Usage: rename"},
		{name: "unknown flag", args: []string{"-bogus"}, code: exitUsage, want: "flag provided but not defined"},
		{name: "too many arguments", args: []string{"one", "two"}, code: exitUsage, want: "unexpected argument"},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			t.Parallel()

			var stdout, stderr bytes.Buffer
			if code := run(tt.args, &stdout, &stderr); code != tt.code {
				t.Fatalf("run(%q) = %d, want %d", tt.args, code, tt.code)
			}
			if !strings.Contains(stderr.String(), tt.want) {
				t.Fatalf("stderr = %q, want %q", stderr.String(), tt.want)
			}
		})
	}
}

func TestRunMissingDirectory(t *testing.T) {
	t.Parallel()

	var stdout, stderr bytes.Buffer
	if code := run([]string{filepath.Join(t.TempDir(), "missing")}, &stdout, &stderr); code != exitError {
		t.Fatalf("run() = %d, want %d", code, exitError)
	}
	if !strings.Contains(stderr.String(), "no such file") {
		t.Fatalf("stderr = %q, want the underlying error", stderr.String())
	}
}

func writeFile(t *testing.T, dir, name string) {
	t.Helper()

	path := filepath.Join(dir, name)
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
}
