#!/usr/bin/env bash
# QA-PRMT-012: Error messages use consistent style
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-PRMT-012: Error message style"

file=$(qa_tmpfile_nl "prmt012.txt" "original")
qa_start "$file"
qa_send "edit"
mv "$file" "$file.orig"
mkdir "$file"
qa_keys ctrl-s
qa_assert_expect "Save failed" "error identifies the failed operation"
qa_assert_not_screen 'at .*(\.pm|zepto) line [0-9]+|Carp' "no Perl stack trace"
qa_keys ctrl-q
qa_send "n"
qa_summary
