#!/bin/bash
cd "$(dirname "$0")"
swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path .build/modules -import-objc-header Bridge.h -typecheck *.swift
