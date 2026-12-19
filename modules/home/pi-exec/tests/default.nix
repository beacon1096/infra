{ lib, runCommand, python3, pi-coding-agent }:

let
  cases = [
    "success"
    "failure"
    "timeout"
    "cancel"
    "yield"
    "foreground"
    "multiple"
    "backlog"
    "observed"
    "tree"
    "status"
    "truncate"
    "progress_head_tail"
    "rpc"
    "abort"
    "abort_resume"
    "error_resume"
    "restart_recovery"
  ];
in
runCommand "pi-exec-smoke"
{
  nativeBuildInputs = [ python3 pi-coding-agent ];
  PI_EXEC_EXTENSION = ../extension.ts;
} ''
  export HOME="$TMPDIR/home"
  mkdir -p "$HOME"
  ${lib.concatMapStringsSep "\n" (case: ''
    echo "== pi-exec smoke: ${case}"
    python3 ${./smoke.py} ${case}
  '') cases}
  touch "$out"
''
