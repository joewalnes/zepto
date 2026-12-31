#!/usr/bin/env bash
# QA-XFM-012 / QA-REG-245: Preserves trailing newline behavior
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-XFM-012: Transform preserves trailing newline"

file=$(qa_tmpfile_nl "xfm012.txt" "line one
line two")
qa_start "$file"

# Select line one including its newline. An unconditional chomp merges lines.
qa_keys shift-down
qa_keys alt-t
qa_keys ctrl-a
qa_send "tr a-z A-Z"
qa_keys enter
qa_assert_expect 'LINE ONE' 'first line transformed'
qa_keys ctrl-s
qa_assert_file_contains "$file" '^LINE ONE$' "selected newline retained"
qa_assert_file_contains "$file" '^line two$' "next line stays separate"
qa_keys ctrl-q
qa_summary
