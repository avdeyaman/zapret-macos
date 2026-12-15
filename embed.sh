#!/bin/bash
set -eu
# Compile only project-owned static assets into the privileged request.
{
  echo 'enum Embedded {'
  printf 'static let mapping = "%s"\n' "$(base64 < Resources/Flowseal.json | tr -d '\n')"
  printf 'static let script = "%s"\n' "$(base64 < engine.sh | tr -d '\n')"
  echo 'static let data = ['
  for f in Resources/{Profiles/*.conf,Packets/*.bin,ipset-exclude.txt,list-*.txt}; do
    printf '"%s":"%s",\n' "${f##*/}" "$(base64 < "$f" | tr -d '\n')"
  done
  echo ']}'
} > build/Embedded.swift
