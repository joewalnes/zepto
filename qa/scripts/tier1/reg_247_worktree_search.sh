#!/usr/bin/env bash
# QA-REG-247: find in files uses Git when .git is a file.
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-REG-247: Find in files in a linked Git checkout"

qa_project
git init -q --separate-git-dir="$QA_TMPDIR/metadata"
echo 'starting document' > start.txt
echo 'worktree_marker' > indexed.txt
echo 'worktree_marker' > untracked.txt
git add start.txt indexed.txt
qa_start --no-tree start.txt
qa_keys ctrl-space
qa_send "find in"
qa_keys enter
qa_send 'worktree_marker'
qa_assert_expect 'indexed\.txt' 'finds the tracked file'
qa_assert_not_screen 'untracked\.txt|git version' 'uses git grep without writing a version banner'
qa_keys escape
qa_keys ctrl-q
qa_summary
