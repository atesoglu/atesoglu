// Command rename tidies the file names directly inside a directory.
package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

const name = "rename"

const usageHeader = `Usage: rename [flags] [dir]

rename tidies the file names directly inside dir (default "."). Directories,
dotfiles, and symlinks are left alone. Each name is rewritten by removing the
tokens listed in -strip, replacing underscores with spaces, then collapsing
and trimming the remaining spaces. An existing file is never overwritten.

Flags:
`

// Exit codes, following the convention used by the Go tools themselves.
const (
	exitError = 1
	exitUsage = 2
)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet(name, flag.ContinueOnError)
	fs.SetOutput(stderr)
	fs.Usage = func() {
		fmt.Fprint(fs.Output(), usageHeader)
		fs.PrintDefaults()
	}

	var dryRun bool
	fs.BoolVar(&dryRun, "dry-run", false, "Report the plan without renaming anything")
	fs.BoolVar(&dryRun, "n", false, "Alias for -dry-run")
	strip := fs.String("strip", "", "Comma-separated tokens to remove, case-insensitively")

	if err := fs.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return 0
		}
		return exitUsage
	}

	if fs.NArg() > 1 {
		fmt.Fprintf(stderr, "%s: unexpected argument %q\n", name, fs.Arg(1))
		fs.Usage()
		return exitUsage
	}

	dir := "."
	if fs.NArg() == 1 {
		dir = fs.Arg(0)
	}

	plan, err := planRenames(dir, parseTokens(*strip))
	if err != nil {
		fmt.Fprintf(stderr, "%s: %v\n", name, err)
		return exitError
	}

	return apply(dir, plan, dryRun, stdout, stderr)
}

// parseTokens splits a comma-separated list, dropping blanks.
func parseTokens(s string) []string {
	var tokens []string
	for _, token := range strings.Split(s, ",") {
		if token = strings.TrimSpace(token); token != "" {
			tokens = append(tokens, token)
		}
	}
	return tokens
}

// tidier rewrites one file name at a time.
type tidier struct {
	strip  []*regexp.Regexp
	spaces *regexp.Regexp
}

func newTidier(tokens []string) *tidier {
	t := &tidier{spaces: regexp.MustCompile(` +`)}
	for _, token := range tokens {
		// The separator is part of the match, so a token cannot eat the start
		// of an unrelated name when no separator follows it.
		t.strip = append(t.strip, regexp.MustCompile(`(?i)`+regexp.QuoteMeta(token)+`[-_. ]`))
	}
	return t
}

func (t *tidier) tidy(s string) string {
	for _, re := range t.strip {
		s = re.ReplaceAllString(s, "")
	}
	s = strings.ReplaceAll(s, "_", " ")
	s = t.spaces.ReplaceAllString(s, " ")
	return strings.TrimSpace(s)
}

type rename struct {
	from, to string
}

type skip struct {
	name   string
	reason string
}

type plan struct {
	renames []rename
	skips   []skip
}

func planRenames(dir string, tokens []string) (plan, error) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return plan{}, err
	}

	tidy := newTidier(tokens)
	claimed := make(map[string]string)
	var p plan

	for _, entry := range entries {
		old := entry.Name()

		// ReadDir lists dotfiles; the shell glob this replaces did not.
		if strings.HasPrefix(old, ".") {
			continue
		}

		info, err := entry.Info()
		if err != nil {
			return plan{}, err
		}
		// Directories, symlinks, sockets, and devices are left alone.
		if !info.Mode().IsRegular() {
			continue
		}

		newName := tidy.tidy(old)
		if newName == old {
			continue
		}

		switch {
		case !validName(newName):
			p.skips = append(p.skips, skip{old, fmt.Sprintf("rules produced an unusable name (%q)", newName)})
			continue
		case claimed[newName] != "":
			p.skips = append(p.skips, skip{old, fmt.Sprintf("%q is also the target of %q", newName, claimed[newName])})
			continue
		}

		taken, err := targetExists(filepath.Join(dir, newName))
		if err != nil {
			return plan{}, err
		}
		if taken {
			p.skips = append(p.skips, skip{old, fmt.Sprintf("%q already exists", newName)})
			continue
		}

		claimed[newName] = old
		p.renames = append(p.renames, rename{old, newName})
	}

	return p, nil
}

// validName rejects names that would leave the directory or cannot exist.
func validName(s string) bool {
	if s == "" || s == "." || s == ".." {
		return false
	}
	return !strings.ContainsRune(s, '/') && !strings.ContainsRune(s, filepath.Separator)
}

func targetExists(path string) (bool, error) {
	_, err := os.Lstat(path)
	switch {
	case err == nil:
		return true, nil
	case errors.Is(err, fs.ErrNotExist):
		return false, nil
	default:
		return false, err
	}
}

func apply(dir string, p plan, dryRun bool, stdout, stderr io.Writer) int {
	skipped := 0
	for _, s := range p.skips {
		fmt.Fprintf(stderr, "skipped %s: %s\n", s.name, s.reason)
		skipped++
	}

	renamed := 0
	for _, r := range p.renames {
		if dryRun {
			fmt.Fprintf(stdout, "would rename: %s -> %s\n", r.from, r.to)
			renamed++
			continue
		}

		// Re-check right before the rename: Rename replaces the target on Unix,
		// unlike "mv -n".
		taken, err := targetExists(filepath.Join(dir, r.to))
		if err != nil {
			fmt.Fprintf(stderr, "%s: %v\n", name, err)
			return exitError
		}
		if taken {
			fmt.Fprintf(stderr, "skipped %s: %q appeared while renaming\n", r.from, r.to)
			skipped++
			continue
		}

		if err := os.Rename(filepath.Join(dir, r.from), filepath.Join(dir, r.to)); err != nil {
			fmt.Fprintf(stderr, "%s: %v\n", name, err)
			return exitError
		}
		fmt.Fprintf(stdout, "renamed: %s -> %s\n", r.from, r.to)
		renamed++
	}

	if dryRun {
		fmt.Fprintf(stdout, "dry run: %d would be renamed, %d skipped.\n", renamed, skipped)
	} else {
		fmt.Fprintf(stdout, "renamed %d, skipped %d.\n", renamed, skipped)
	}

	return 0
}
