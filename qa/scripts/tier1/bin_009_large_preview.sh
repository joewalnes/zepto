#!/usr/bin/env bash
# QA-BIN-009 / QA-REG-240: a preview must never replace the complete file.
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-BIN-009: Large file preview and save"

qa_project
echo 'small document' > a.txt
perl -e 'print "preview start\n", ("some content\n" x 9000), "tail sentinel\n"' > b.txt
cp b.txt "$QA_TMPDIR/original"
qa_start --tree a.txt
qa_assert_expect 'small document' "opened small file"
qa_keys ctrl-b
qa_keys down
qa_assert_expect 'preview start' "large file is being previewed"
qa_keys ctrl-s
qa_assert_expect 'Open the full file' "partial save is refused"
if cmp -s b.txt "$QA_TMPDIR/original"; then
    qa_pass "saving a preview leaves every byte intact"
else
    qa_fail "saving a preview changed the file"
fi

# Two rapid clicks on b.txt in the tree should open its complete contents.
qa_raw $'\x1b[<0;5;2M\x1b[<0;5;2m\x1b[<0;5;2M\x1b[<0;5;2m'
qa_raw $'\x1b[1;5F'  # Ctrl+End
qa_assert_expect 'tail sentinel' "double-click loads the complete document"
qa_keys ctrl-q
qa_summary
