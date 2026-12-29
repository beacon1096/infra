import http.server, json, threading, subprocess, os, time, pathlib, sys
import tempfile
import queue

extension = pathlib.Path(os.environ.get('PI_EXEC_EXTENSION', pathlib.Path(__file__).resolve().parents[1] / 'extension.ts'))
base = pathlib.Path(tempfile.mkdtemp(prefix='pi-exec-test-'))
case = sys.argv[1]
folder = base / case
folder.mkdir()
for f in ['session.jsonl', 'events.jsonl']:
    (folder / f).unlink(missing_ok=True)

error_injected = False


def log(event, **kw):
    with (folder / 'events.jsonl').open('a') as f:
        f.write(json.dumps(dict(time=int(time.time() * 1000), event=event, **kw)) + '\n')


class Handler(http.server.BaseHTTPRequestHandler):

    def log_message(self, *args):
        pass

    def do_POST(self):
        global error_injected
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        msgs = body['messages']
        log('model_request', messages=msgs)
        completed = any((m.get('role') == 'user' and 'Task exec-1:' in str(m.get('content')) for m in msgs))
        tool = any((m.get('role') == 'tool' for m in msgs))
        visible_output = '\n'.join(str(m.get('content')) for m in msgs if m.get('role') in ['tool', 'user'])

        if case == 'error_resume' and tool and not error_injected:
            error_injected = True
            time.sleep(1.5)
            self.send_response(500)
            self.send_header('Content-Type', 'application/json')
            self.end_headers()
            self.wfile.write(b'{"error":{"message":"mock upstream 500"}}')
            self.wfile.flush()
            return

        if case == 'restart_recovery' and 'Task exec-1: lost' in visible_output:
            if 'AFTER_RESTART' in visible_output and 'Task exec-2: completed' in visible_output:
                delta = {'content': 'VERIFIED_RESTART_RECOVERY'}
                finish = 'stop'
            else:
                delta = {'tool_calls': [
                    {'index': 0, 'id': 'recover_status', 'type': 'function', 'function': {'name': 'exec_status', 'arguments': '{}'}},
                    {'index': 1, 'id': 'recover_bash', 'type': 'function', 'function': {'name': 'bash', 'arguments': json.dumps({'command': 'echo AFTER_RESTART', 'background': False})}},
                ]}
                finish = 'tool_calls'
        elif case in ['abort', 'abort_resume'] and completed and 'SECOND_COMPLETE' not in visible_output:
            time.sleep(5)
            delta = {'content': 'WAKE_TURN_FINISHED'}
            finish = 'stop'
        elif case == 'abort_resume' and 'SECOND_COMPLETE' in visible_output:
            delta = {'content': 'VERIFIED_COMPLETION_8291'}
            finish = 'stop'
        elif case == 'error_resume' and 'UNIQUE_COMPLETION_8291' in visible_output and 'SECOND_COMPLETE' in visible_output:
            delta = {'content': 'VERIFIED_COMPLETION_8291'}
            finish = 'stop'
        elif case == 'observed' and any(str(m.get('tool_call_id', '')).startswith('observe_') for m in msgs):
            delta = {'content': 'VERIFIED_COMPLETION_8291'}
            finish = 'stop'
        elif case == 'observed' and tool:
            time.sleep(1.5)
            delta = {'tool_calls': [{'index': 0, 'id': 'observe_0', 'type': 'function', 'function': {'name': 'exec_status', 'arguments': json.dumps({'taskId': 'exec-1'})}}]}
            finish = 'tool_calls'
        elif case == 'status' and completed and not any(str(m.get('tool_call_id', '')).startswith('status_') for m in msgs):
            delta = {'tool_calls': [{'index': i, 'id': f'status_{i}', 'type': 'function', 'function': {'name': 'exec_status', 'arguments': json.dumps({'taskId': 'exec-1'})}} for i in range(2)]}
            finish = 'tool_calls'
        elif case == 'foreground' and tool and 'UNIQUE_COMPLETION_8291' in visible_output:
            delta = {'content': 'VERIFIED_COMPLETION_8291'}
            finish = 'stop'
        elif case in ['cancel', 'tree'] and tool and 'cancelled' in visible_output:
            delta = {'content': 'VERIFIED_COMPLETION_8291'}
            finish = 'stop'
        elif completed and (case in ['cancel', 'tree', 'timeout'] or 'UNIQUE_COMPLETION_8291' in visible_output) and (case not in ['multiple', 'backlog'] or 'SECOND_COMPLETE' in visible_output):
            delta = {'content': 'VERIFIED_COMPLETION_8291'}
            finish = 'stop'
        elif case == 'rpc' and any('RPC_NEW_PROMPT' in str(m.get('content')) for m in msgs):
            delta = {'content': 'RPC_NEW_PROMPT_ACCEPTED'}
            finish = 'stop'
        elif tool and case in ['cancel', 'tree'] and (not any((m.get('role') == 'tool' and 'cancelled' in str(m.get('content')) for m in msgs))):
            delta = {'tool_calls': [{'index': 0, 'id': 'call_cancel', 'type': 'function', 'function': {'name': 'exec_cancel', 'arguments': json.dumps({'taskId': 'exec-1'})}}]}
            finish = 'tool_calls'
        elif tool:
            if case == 'backlog':
                time.sleep(3)
            delta = {'content': 'INITIAL_TURN_FINISHED'}
            finish = 'stop'
        else:
            command = 'sleep 1; echo UNIQUE_COMPLETION_8291' + ('; exit 7' if case == 'failure' else '')
            if case == 'yield':
                command = 'sleep 5; echo UNIQUE_COMPLETION_8291'
            if case == 'rpc':
                command = 'sleep 3; echo UNIQUE_COMPLETION_8291'
            if case in ['abort', 'abort_resume', 'error_resume']:
                command = 'sleep 1; echo UNIQUE_COMPLETION_8291'
            if case == 'restart_recovery':
                command = 'sleep 30'
            if case in ['timeout', 'cancel']:
                command = 'exec sleep 20'
            if case == 'foreground':
                command = 'echo UNIQUE_COMPLETION_8291'
            if case == 'truncate':
                command = 'seq 1 2000; echo UNIQUE_COMPLETION_8291'
            if case == 'logcap':
                command = 'head -c 70000000 /dev/zero; echo UNIQUE_COMPLETION_8291'
            if case == 'progress_head_tail':
                command = r"printf 'HEAD_ERROR_MARKER_111\n'; seq -f 'filler line %g' 1 500; printf 'downloading 10%%\rdownloading 50%%\rPROGRESS_FINAL_100%%\nUNIQUE_COMPLETION_8291\n'"
            if case == 'tree':
                command = '(sleep 2; touch child-survived) & wait'
            delta = {'tool_calls': [{'index': 0, 'id': 'call_exp', 'type': 'function', 'function': {'name': 'bash', 'arguments': json.dumps(dict(command=command, background=case not in ['yield', 'foreground'], **{'timeout': 0.2} if case == 'timeout' else {}))}}]}
            finish = 'tool_calls'
            if case in ['multiple', 'abort', 'abort_resume', 'error_resume', 'backlog']:
                second = (
                    'sleep 4; echo SECOND_COMPLETE' if case == 'error_resume'
                    else 'sleep 3; echo SECOND_COMPLETE' if case in ['abort', 'abort_resume']
                    else 'sleep 2; echo SECOND_COMPLETE' if case == 'backlog'
                    else 'sleep 1.05; echo SECOND_COMPLETE'
                )
                delta['tool_calls'].append({'index': 1, 'id': 'call_second', 'type': 'function', 'function': {'name': 'bash', 'arguments': json.dumps({'command': second, 'background': True})}})
            if case == 'backlog':
                for index in range(2, 9):
                    delta['tool_calls'].append({'index': index, 'id': f'call_extra_{index}', 'type': 'function', 'function': {'name': 'bash', 'arguments': json.dumps({'command': f'sleep 1.{index}; echo EXTRA_{index}', 'background': True})}})

        try:
            self.send_response(200)
            self.send_header('Content-Type', 'text/event-stream')
            self.end_headers()
            for d, fin in [({'role': 'assistant'}, None), (delta, None), ({}, finish)]:
                self.wfile.write(('data: ' + json.dumps({'id': 'chatcmpl-test', 'object': 'chat.completion.chunk', 'created': int(time.time()), 'model': 'mock', 'choices': [{'index': 0, 'delta': d, 'finish_reason': fin}]}) + '\n\n').encode())
            self.wfile.write(b'data: [DONE]\n\n')
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass


server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
agent_dir = folder / 'agent'
agent_dir.mkdir()
(agent_dir / 'models.json').write_text(json.dumps({'providers': {'mock': {'baseUrl': f'http://127.0.0.1:{server.server_port}/v1', 'api': 'openai-completions', 'apiKey': 'test', 'models': [{'id': 'mock', 'name': 'Mock', 'reasoning': False, 'input': ['text'], 'contextWindow': 128000, 'maxTokens': 1000, 'cost': {'input': 0, 'output': 0, 'cacheRead': 0, 'cacheWrite': 0}}]}}}))
if case == 'error_resume':
    (agent_dir / 'settings.json').write_text(json.dumps({'retry': {'enabled': False}}))

env = dict(os.environ, PI_CODING_AGENT_DIR=str(agent_dir), PI_OFFLINE='1', PI_TELEMETRY='0')
if case == 'yield':
    env['PI_EXEC_YIELD_MS'] = '3000'

cmd = [os.environ.get('PI_BIN', 'pi'), '-p', '--mode', 'json', '--session', str(folder / 'session.jsonl'), '--no-extensions', '--no-skills', '--no-prompt-templates', '--no-context-files', '--offline', '-e', str(extension)]
cmd += ['--provider', 'mock', '--model', 'mock', '--tools', 'bash,exec_cancel,exec_status', 'Run the command in background then finish this turn. Process the automatic result when it arrives.']
log('launch', command=cmd)


def start_rpc(stderr_path):
    rpc_cmd = list(cmd)
    rpc_cmd.remove('-p')
    rpc_cmd[rpc_cmd.index('--mode') + 1] = 'rpc'
    rpc_cmd.pop()
    events = queue.Queue()
    seen = []
    stderr_file = stderr_path.open('w')
    process = subprocess.Popen(rpc_cmd, env=env, cwd=folder, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=stderr_file, text=True)

    def read_events():
        for line in process.stdout:
            line = line.strip()
            if line:
                events.put(json.loads(line))

    threading.Thread(target=read_events, daemon=True).start()

    def send(message):
        process.stdin.write(json.dumps(message) + '\n')
        process.stdin.flush()

    def until(predicate, timeout=15):
        deadline = time.monotonic() + timeout
        while True:
            event = events.get(timeout=max(0.01, deadline - time.monotonic()))
            seen.append(event)
            assert event.get('success') is not False, event
            assert event.get('type') != 'extension_error', event
            if predicate(event):
                return event

    def drain_events():
        while not events.empty():
            seen.append(events.get_nowait())

    return process, stderr_file, seen, send, until, drain_events


if case in ['rpc', 'abort', 'abort_resume', 'error_resume', 'restart_recovery']:
    process, stderr_file, seen, send, until, drain_events = start_rpc(folder / 'stderr')
    try:
        if case in ['abort', 'abort_resume']:
            send({'id': 'first', 'type': 'prompt', 'message': 'Start background work.'})
            until(lambda event: event.get('type') == 'agent_settled')
            until(lambda event: event.get('type') == 'agent_start')
            time.sleep(3.5)
            start = time.monotonic()
            send({'id': 'drain', 'type': 'clear_queue'})
            until(lambda event: event.get('command') == 'clear_queue')
            send({'id': 'stop', 'type': 'abort'})
            until(lambda event: event.get('command') == 'abort', timeout=20)
            ack = time.monotonic() - start
            log('abort_ack_seconds', seconds=ack)
            assert ack < 2, (ack, seen)
            starts = sum(1 for event in seen if event.get('type') == 'agent_start')
            time.sleep(2.5)
            drain_events()
            assert sum(1 for event in seen if event.get('type') == 'agent_start') == starts, seen
            if case == 'abort':
                print('PASS', case, folder, f'ack={ack:.2f}s')
                sys.exit(0)
            send({'id': 'resume', 'type': 'prompt', 'message': 'resume'})
            until(lambda event: event.get('type') == 'message_end' and 'VERIFIED_COMPLETION_8291' in str(event))
            until(lambda event: event.get('type') == 'agent_settled')
            assert any('SECOND_COMPLETE' in str(event) for event in seen), seen
            assert any('Task exec-2: completed' in str(event) for event in seen), seen
            print('PASS', case, folder, f'ack={ack:.2f}s')
            sys.exit(0)

        if case == 'error_resume':
            send({'id': 'first', 'type': 'prompt', 'message': 'Start background work.'})
            until(lambda event: event.get('type') == 'agent_settled')
            starts = sum(1 for event in seen if event.get('type') == 'agent_start')
            time.sleep(3.5)
            drain_events()
            assert sum(1 for event in seen if event.get('type') == 'agent_start') == starts, seen
            send({'id': 'resume', 'type': 'prompt', 'message': 'continue'})
            until(lambda event: event.get('type') == 'message_end' and 'VERIFIED_COMPLETION_8291' in str(event))
            until(lambda event: event.get('type') == 'agent_settled')
            joined = '\n'.join(json.dumps(event) for event in seen)
            assert 'Task exec-1: completed' in joined and 'UNIQUE_COMPLETION_8291' in joined, seen
            assert 'Task exec-2: completed' in joined and 'SECOND_COMPLETE' in joined, seen
            print('PASS', case, folder)
            sys.exit(0)

        if case == 'restart_recovery':
            send({'id': 'first', 'type': 'prompt', 'message': 'Start background work.'})
            until(lambda event: event.get('type') == 'agent_settled')
            process.kill()
            process.wait(timeout=10)
            stderr_file.close()

            process, stderr_file, seen2, send2, until2, _ = start_rpc(folder / 'stderr2')
            send2({'id': 'after', 'type': 'prompt', 'message': 'Check status and run a follow-up.'})
            until2(lambda event: event.get('type') == 'message_end' and 'VERIFIED_RESTART_RECOVERY' in str(event))
            until2(lambda event: event.get('type') == 'agent_settled')
            seen = seen2
            recovery_msgs = [
                e for e in seen2
                if e.get('type') == 'message_end'
                and e.get('message', {}).get('role') == 'custom'
                and e.get('message', {}).get('customType') == 'exec-recovery'
            ]
            assert recovery_msgs and 'Task exec-1: lost' in str(recovery_msgs[0]), seen2
            status_results = [
                e['result'] for e in seen2
                if e.get('type') == 'tool_execution_end' and e.get('toolName') == 'exec_status'
            ]
            assert status_results, seen2
            status_text = str(status_results[0])
            assert 'Task exec-1: lost' in status_text and 'Output:' in status_text and 'No matching tasks' not in status_text, status_text
            bash_results = [
                e['result'] for e in seen2
                if e.get('type') == 'tool_execution_end' and e.get('toolName') == 'bash'
            ]
            assert bash_results, seen2
            bash_text = str(bash_results[0])
            assert 'Task exec-2: completed' in bash_text and 'AFTER_RESTART' in bash_text, bash_text
            print('PASS', case, folder)
            sys.exit(0)

        send({'id': 'first', 'type': 'prompt', 'message': 'Start background work.'})
        until(lambda event: event.get('type') == 'agent_settled')
        assert not any('exec-completion' in str(event) for event in seen), seen
        send({'id': 'second', 'type': 'prompt', 'message': 'RPC_NEW_PROMPT'})
        until(lambda event: event.get('type') == 'message_end' and 'RPC_NEW_PROMPT_ACCEPTED' in str(event))
        assert not any('exec-completion' in str(event) for event in seen), seen
        until(lambda event: event.get('type') == 'message_end' and 'VERIFIED_COMPLETION_8291' in str(event))
        until(lambda event: event.get('type') == 'agent_settled')
        assert any('Task exec-1: completed' in str(event) for event in seen)
    finally:
        if process.poll() is None:
            process.terminate()
            process.wait(timeout=10)
        stderr_file.close()
        (folder / 'stdout.jsonl').write_text('\n'.join(json.dumps(event) for event in seen))
        server.shutdown()
    print('PASS', case, folder)
    sys.exit(0)

try:
    p = subprocess.run(cmd, env=env, cwd=folder, stdin=subprocess.DEVNULL, stdout=(folder / 'stdout.jsonl').open('w'), stderr=(folder / 'stderr').open('w'), timeout=45)
    log('exit', code=p.returncode)
    print(case, p.returncode)
except subprocess.TimeoutExpired:
    log('harness_timeout')
    raise
server.shutdown()
output = (folder / 'stdout.jsonl').read_text()
assert 'VERIFIED_COMPLETION_8291' in output, (folder, (folder / 'stderr').read_text())
expected = {
    'success': 'completed',
    'failure': 'failed',
    'timeout': 'timed_out',
    'cancel': 'cancelled',
    'yield': 'completed',
    'foreground': 'completed',
    'multiple': 'completed',
    'backlog': 'completed',
    'observed': 'completed',
    'tree': 'cancelled',
    'status': 'completed',
    'truncate': 'completed',
    'logcap': 'completed',
    'progress_head_tail': 'completed',
}[case]
assert f'Task exec-1: {expected}' in output, output
assert p.returncode == 0
if case == 'foreground':
    assert 'exec-completion' not in output
if case in ['multiple', 'backlog']:
    assert 'Task exec-2: completed' in output
events = [json.loads(line) for line in output.splitlines()]
if case == 'yield':
    bash_results = [event['result'] for event in events if event.get('type') == 'tool_execution_end' and event.get('toolName') == 'bash']
    assert bash_results and 'did not finish within 3s; automatically moved to background' in str(bash_results[0]), bash_results
    assert 'end this turn with no tool calls' in str(bash_results[0]), bash_results
if case == 'success':
    bash_results = [event['result'] for event in events if event.get('type') == 'tool_execution_end' and event.get('toolName') == 'bash']
    assert bash_results and 'started in background' in str(bash_results[0]), bash_results
entries = [json.loads(line) for line in (folder / 'session.jsonl').read_text().splitlines()]
notifications = [entry for entry in entries if entry.get('type') == 'custom_message' and entry.get('customType') == 'exec-completion']
for notification in notifications:
    assert len(notification['content'].encode()) <= 8192
    assert notification['display'] is False
if case == 'multiple':
    assert len(notifications) == 1, notifications
    assert len(notifications[0]['details']['tasks']) == 2
if case == 'backlog':
    assert len(notifications) == 1, notifications
    assert len(notifications[0]['details']['tasks']) == 9
    requests = [json.loads(line) for line in (folder / 'events.jsonl').read_text().splitlines() if '"model_request"' in line]
    assert len(requests) == 3, requests
    for req in requests:
        roles = [m.get('role') for m in req['messages']]
        for prev, curr in zip(roles, roles[1:]):
            assert not (prev == 'user' and curr == 'user'), roles
if case == 'observed':
    assert not notifications, notifications
if case in ['cancel', 'tree']:
    assert not notifications, notifications
if case == 'status':
    results = [event['result'] for event in events if event.get('type') == 'tool_execution_end' and event.get('toolName') == 'exec_status']
    assert len(results) == 2
    assert all('UNIQUE_COMPLETION_8291' not in str(result) and 'Bytes:' in str(result) for result in results)
if case in ['truncate', 'logcap', 'progress_head_tail']:
    content = notifications[0]['content']
    assert 'UNIQUE_COMPLETION_8291' in content
    assert len(content.splitlines()) <= 84
    path = pathlib.Path(notifications[0]['details']['tasks'][0]['outputPath'])
    if case == 'logcap':
        assert path.stat().st_size == 64 * 1024 * 1024
        assert 'Log truncated' in content
    elif case == 'truncate':
        assert path.read_text().startswith('1\n2\n')
    elif case == 'progress_head_tail':
        assert 'HEAD_ERROR_MARKER_111' in content, content
        assert 'PROGRESS_FINAL_100%' in content, content
        assert 'downloading 10%' not in content, content
if case == 'tree':
    time.sleep(2.5)
    assert not (folder / 'child-survived').exists()
print('PASS', case, folder)
