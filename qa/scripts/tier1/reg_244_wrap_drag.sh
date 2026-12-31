#!/usr/bin/env bash
# QA-REG-244: selecting above a wrapped viewport must stop at the start.
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-REG-244: Drag above the first visual row"

file=$(qa_tmpfile_nl "drag.txt" "first line with enough words to wrap onto the next row of an eighty-column terminal when opened as prose
second line
tail sentinel")
qa_start --no-tree "$file"
qa_assert_expect '↪' 'text is wrapped'
# Press in the second line, drag up to the ruler and release.
qa_raw $'\x1b[<0;12;5M\x1b[<32;12;2M\x1b[<0;12;2m'
qa_assert_cursor_at '1:1' 'drag stops at the start'
qa_send 'X'
qa_assert_not_screen 'first line' 'replacement removed the prefix'
qa_assert_screen 'tail sentinel' 'replacement preserved the end'
qa_keys ctrl-q
qa_send 'n'
qa_summary
