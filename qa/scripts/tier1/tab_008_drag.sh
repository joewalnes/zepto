#!/usr/bin/env bash
# QA-TAB-008 / QA-REG-246: the tab bar is on row one, above the ruler.
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-TAB-008: Drag a tab to reorder it"

a=$(qa_tmpfile_nl "a.txt" "first body")
b=$(qa_tmpfile_nl "b.txt" "second body")
qa_start --no-tree "$a" "$b"
qa_assert_expect 'a\.txt.*b\.txt' 'A starts before B'
qa_raw $'\x1b[<0;5;1M\x1b[<32;22;2M\x1b[<0;22;2m'
qa_assert_screen 'a\.txt.*b\.txt' 'dragging onto the ruler leaves the order unchanged'
qa_raw $'\x1b[<0;5;1M\x1b[<32;22;1M\x1b[<0;22;1m'
qa_assert_expect 'b\.txt.*a\.txt' 'dragging along the tab bar moves A past B'
qa_assert_screen 'first body' 'moved document stays active'
qa_keys ctrl-q
qa_summary
