#!/usr/bin/env bash
# QA-UNDO-007 / QA-REG-242: undo and redo across a save point.
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-UNDO-007: Undo past save prompts before quitting"

file=$(qa_tmpfile_nl "undo007.txt" "original")
qa_start "$file"
qa_assert_expect 'original' "document is open"
qa_keys end
qa_send 'X'
qa_keys ctrl-s
qa_assert_file_contains "$file" '^originalX$' "edit reached disk"
qa_keys ctrl-z
qa_assert_not_screen 'originalX' "undo removes the saved edit"
qa_assert_expect '●' "undo past save marks the tab dirty"
qa_keys ctrl-q
qa_assert_expect 'Save changes' "quit warns about the undo"
qa_send 'c'
qa_keys ctrl-y
qa_assert_expect 'originalX' "redo restores the saved text"
qa_assert_not_screen '●' "redo back to disk clears the dirty flag"
qa_keys ctrl-q
qa_summary
