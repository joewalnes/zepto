#!/usr/bin/env bash
# QA-XFM-009 / QA-REG-245: UTF-8 preserved through transform
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-XFM-009: UTF-8 preserved through transform"

file=$(qa_tmpfile_nl "xfm009.txt" "café ☃ 日本語")
qa_start "$file"
qa_keys alt-t
qa_keys ctrl-a
qa_send "printf 'result '; cat"
qa_keys enter
qa_assert_expect 'result café ☃ 日本語' 'transform preserves Unicode characters'
qa_keys ctrl-s
qa_assert_file_contains "$file" '^result café ☃ 日本語$' "saved UTF-8 bytes round-trip"
qa_keys ctrl-q
qa_summary
