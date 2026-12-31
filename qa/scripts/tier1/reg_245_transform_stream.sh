#!/usr/bin/env bash
# QA-REG-245: the transform must drain stdout while writing a large input.
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-REG-245: Transform larger than the pipe buffers"

file="$QA_TMPDIR/stream.txt"
perl -e 'print "alpha beta gamma delta\n" x 16000, "last line\n"' > "$file"
qa_start --no-tree "$file"
qa_assert_expect 'alpha beta' 'input rendered'
qa_keys alt-t
qa_keys ctrl-a
qa_send "printf 'prefix '; cat"
qa_keys enter
# Select All leaves the cursor at EOF. Bring the transformed prefix into view.
qa_raw $'\x1b[1;5H'
qa_assert_expect 'prefix alpha beta' 'shell transform finishes and redraws'
qa_keys ctrl-s
qa_assert_file_contains "$file" '^prefix alpha beta gamma delta$' 'prefix saved'
qa_assert_file_contains "$file" '^last line$' 'end of input saved'
qa_keys ctrl-q
qa_summary
