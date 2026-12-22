#!/bin/sh
# Start MIT/GNU Scheme from the lib folder next to this file, wherever
# the package is, also through a symbolic link to this file (README.txt).
self=$0
while [ -L "$self" ]; do
  link=$(readlink "$self")
  case $link in
    /*) self=$link ;;
    *) self=$(dirname "$self")/$link ;;
  esac
done
here=$(cd "$(dirname "$self")" && pwd)
exec "$here/lib/mit-scheme" --library "$here/lib" @OPTIONS@ "$@"
