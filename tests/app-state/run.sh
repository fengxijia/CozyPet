#!/bin/sh
set -eu
repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
check_dir="$repo_root/build/expression-priority-checks"
mkdir -p "$check_dir"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swiftc -parse-as-library -emit-module -emit-object -module-name PetCore "$repo_root/tests/app-state/PetCoreStub.swift" -emit-module-path "$check_dir/PetCore.swiftmodule" -o "$check_dir/PetCore.o"
xcrun swiftc -parse-as-library -I "$check_dir" "$repo_root/Pet_app/Pet_app/PetWindow/PetStateMachine.swift" "$repo_root/tests/app-state/ExpressionPriorityChecks.swift" "$check_dir/PetCore.o" -o "$check_dir/checks"
"$check_dir/checks"
