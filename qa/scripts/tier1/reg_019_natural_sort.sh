#!/usr/bin/env bash
# QA-REG-019: Natural (smart) sort in file tree
source "$(dirname "$0")/../../lib/qa-helpers.sh"
qa_header "QA-REG-019: Natural sort in tree"

qa_project
for n in 10 2 7; do echo "body $n" > "file$n.txt"; done
qa_start --tree file2.txt
qa_assert_expect 'file10\.txt' "all three files fit in the tree"
qa_screen
# Ignore the active tab title and the buffer to the right of the border.
order=$(printf '%s\n' "$QA_SCREEN" | sed 's/│.*//' | grep -oE 'file[0-9]+\.txt' || true)
if [[ "$order" == $'file2.txt\nfile7.txt\nfile10.txt' ]]; then
    qa_pass 'ordered by number'
else
    qa_fail 'ordered by number' "tree order was $order"
fi
qa_keys ctrl-q
qa_summary
