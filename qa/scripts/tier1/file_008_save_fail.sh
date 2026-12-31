#!/usr/bin/env bash
# QA-FILE-008 / QA-REG-249: Save failure shows user-friendly error
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-FILE-008: Save failure message"

file=$(qa_tmpfile_nl "file008.txt" "content")
qa_start "$file"

# Replacing a read-only file can succeed by atomic rename. A directory
# cannot be replaced by the save's temporary file, even as root.
qa_send "x"
mv "$file" "$file.orig"
mkdir "$file"
qa_keys ctrl-s
qa_assert_expect "Save failed" "rename error is visible"
qa_assert_screen "xcontent" "unsaved edits survive the error"
qa_assert_file_contains "$file.orig" '^content$' "original data survives"
qa_keys ctrl-q
qa_assert_expect "Save changes" "the failed save did not clear the dirty flag"
qa_send "n"
qa_summary
