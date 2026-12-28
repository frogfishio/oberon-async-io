#!/bin/sh
# full.sh PROGRAM: runs the test of a full table of files with a small table.
ulimit -n 256 && exec "$1"
