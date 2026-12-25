#!/bin/sh
# Test the same package-vc layout as a GitHub install, without personal config.
# Uses npm's normal cache/registry. Set npm_config_offline=true for cached runs.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
repo=$tmp/emx
mkdir -p "$repo" "$tmp/user"
# No .git, site, var, elpa, installed dependencies or compiled runtime.
git ls-files -co --exclude-standard -- bin/emx emx lisp/agent skills > "$tmp/files"
while IFS= read -r file; do
    if test -f "$file"; then
        mkdir -p "$repo/$(dirname "$file")"
        cp -p "$file" "$repo/$file"
    fi
done < "$tmp/files"
git -C "$repo" init -q
git -C "$repo" add .
git -C "$repo" -c user.name=Test -c user.email=test@example.org -c commit.gpgsign=false commit -qm snapshot
export EMX_TEST_REPO="file://$repo"
run() { emacs -Q --batch --init-directory="$tmp/user" --eval \
  '(progn (require (quote package-vc))
          (setq package-archives nil package-vc-register-as-project nil
                package-native-compile nil)
          (package-initialize))' "$@"; }
run --eval '(package-vc-install `(emx :url ,(getenv "EMX_TEST_REPO")
                                   :vc-backend Git :lisp-dir "lisp/agent"))'
installed=$tmp/user/elpa/emx
test -f "$installed/lisp/agent/emx.elc"
test ! -e "$installed/emx/dist"
round_trip() {
    run -l emx --eval '(progn
      (setq emx-auto-build t)
      (cl-assert (not (featurep (quote init-base))))
      (cl-assert (not (assoc "update" agent-ui--methods)))
      (cl-assert (file-exists-p (expand-file-name "SKILL.md"
                    (cadr (assoc "emacs-atomic-review" agent-session-skills))))))' \
      -l test/agent-emx-test.el --eval \
      '(ert-run-tests-batch-and-exit (quote agent-emx-test-echo-round-trip-and-reconnect))'
}
round_trip
first=$(readlink "$installed/emx/dist")
round_trip
test "$first" = "$(readlink "$installed/emx/dist")"
