#!/usr/bin/env bash
# QA-TAB-016: Close last tab behavior
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-TAB-016: Close last tab"

file=$(qa_tmpfile_nl "tab016.txt" "content")
qa_start "$file"

qa_assert_expect 'content' 'named tab opened'
qa_keys ctrl-w
qa_assert_exited "closing the last clean tab exits"

qa_restart "$file"
qa_send "new "
qa_keys ctrl-w
qa_assert_exited "closing the last dirty tab exits"
qa_assert_file_contains "$file" '^new content$' "saved before exiting"
qa_summary
