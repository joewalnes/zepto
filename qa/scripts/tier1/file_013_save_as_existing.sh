#!/usr/bin/env bash
# QA-FILE-013 / QA-REG-241: first save needs explicit overwrite consent.
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-FILE-013: Confirm overwriting an existing file"

qa_project
echo 'keep me' > other.txt
qa_start --no-tree
qa_keys ctrl-n
qa_send 'my draft'
qa_keys ctrl-s
qa_assert_expect 'Save As' "new document asks for a filename"
qa_send 'other.txt'
qa_keys enter
qa_assert_expect 'Overwrite' "first save requests confirmation"
qa_send 'n'
qa_assert_file_contains other.txt '^keep me$' "declining preserved other.txt"
qa_assert_expect 'my draft' "draft stays open"
qa_keys ctrl-s
qa_send 'other.txt'
qa_keys enter
qa_assert_expect 'Overwrite' "second attempt also needs confirmation"
qa_send 'y'
qa_assert_file_contains other.txt '^my draft$' "accepting writes the draft"
qa_keys ctrl-q
qa_summary
