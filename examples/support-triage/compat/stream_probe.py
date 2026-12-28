"""Probe Blood's live SSE reactor through an isolated loopback nginx."""

import argparse
from contextlib import contextmanager
import os
from pathlib import Path
import platform
import queue
import socket
import subprocess
import tempfile
import threading
import time

from toolchain import candidate

DEADLINE = 5


@contextmanager
def process(command, *, capture_stdout=False, env=None):
    child = subprocess.Popen(
        command, stdout=subprocess.PIPE if capture_stdout else subprocess.DEVNULL,
        stderr=subprocess.STDOUT if capture_stdout else subprocess.PIPE, text=True, env=env,
    )
    output = child.stdout if capture_stdout else child.stderr
    lines = queue.Queue()
    def collect():
        for line in output:
            lines.put(line.rstrip())
    thread = threading.Thread(target=collect, daemon=True)
    thread.start()
    child.log_collector = thread
    try:
        yield child, lines
    finally:
        if child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=2)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait(timeout=2)
        thread.join(timeout=2)
        output.close()


def line_matching(lines, prefix, timeout=DEADLINE):
    end = time.monotonic() + timeout
    seen = []
    while time.monotonic() < end:
        try:
            line = lines.get(timeout=max(0.001, end - time.monotonic()))
        except queue.Empty:
            break
        seen.append(line)
        if line.startswith(prefix):
            return line
    raise AssertionError(f'missing {prefix!r}; stderr={seen!r}')


def listener(binary):
    return process([str(binary)])


def port_of(lines):
    return int(line_matching(lines, 'PORT ').split()[1])


def connect(port, path, timeout=DEADLINE):
    sock = socket.create_connection(('127.0.0.1', port), timeout=timeout)
    sock.settimeout(timeout)
    sock.sendall(f'GET {path} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n'.encode())
    return sock


def remaining(end):
    left = end - time.monotonic()
    if left <= 0:
        raise TimeoutError('absolute probe deadline exceeded')
    return left


def first_response(sock, end=None):
    data = b''
    while b'\r\n\r\n' not in data:
        if end is not None:
            sock.settimeout(remaining(end))
        part = sock.recv(4096)
        if not part:
            raise AssertionError(f'connection closed before headers: {data!r}')
        data += part
        if len(data) > 65536:
            raise AssertionError('response headers exceed 64 KiB')
    head, body = data.split(b'\r\n\r\n', 1)
    return head, body


def event(sock, response=None, end=None):
    head, body = response if response is not None else first_response(sock, end)
    lines = head.split(b'\r\n')
    if not lines[0].startswith(b'HTTP/1.1 200 '):
        raise AssertionError(f'expected HTTP 200 stream, got {lines[0]!r}')
    content_types = [line.split(b':', 1)[1].strip().lower() for line in lines[1:]
                     if b':' in line and line.split(b':', 1)[0].strip().lower() == b'content-type']
    if content_types != [b'text/event-stream']:
        raise AssertionError(f'expected event-stream content type, got {content_types!r}')
    while b'event: progress\nid: 1\ndata: working\n\n' not in body:
        if end is not None:
            sock.settimeout(remaining(end))
        part = sock.recv(4096)
        if not part:
            raise AssertionError(f'connection closed before progress: {body!r}')
        body += part
        if len(body) > 65536:
            raise AssertionError('progress event not found in first 64 KiB')
    return head


def free_port():
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        return sock.getsockname()[1]


def report(name, passed, detail):
    print(f'{"PASS" if passed else "FAIL"} {name}: {detail}', flush=True)


def cache_policy(headers):
    return [line.split(b':', 1)[1].strip().lower() for line in headers.split(b'\r\n')
            if b':' in line and line.split(b':', 1)[0].strip().lower() == b'cache-control']


def acquire(port, path):
    end = time.monotonic() + DEADLINE
    while time.monotonic() < end:
        sock = connect(port, path, remaining(end))
        try:
            head, body = first_response(sock, end)
            if head.split(b'\r\n', 1)[0].startswith(b'HTTP/1.1 200 '):
                event(sock, (head, body), end)
                return sock, head
            if not head.split(b'\r\n', 1)[0].startswith(b'HTTP/1.1 409 '):
                raise AssertionError(f'unexpected slot response: {head!r}')
        except TimeoutError:
            sock.close()
            return None, None
        except BaseException:
            sock.close()
            raise
        sock.close()
        time.sleep(min(.05, max(0, end - time.monotonic())))
    return None, None


def reacquire(port, path='/events'):
    sock, _ = acquire(port, path)
    if sock is None:
        return False
    sock.close()
    return True


def owns_listener(pid, port):
    if platform.system() == 'Linux':
        sockets = set()
        for fd in Path(f'/proc/{pid}/fd').iterdir():
            try:
                sockets.add(os.readlink(fd))
            except FileNotFoundError:
                pass
        for row in Path('/proc/net/tcp').read_text().splitlines()[1:]:
            fields = row.split()
            if fields[1] == f'0100007F:{port:04X}' and fields[3] == '0A':
                return f'socket:[{fields[9]}]' in sockets
        return False
    result = subprocess.run(
        ['lsof', '-nP', '-a', '-p', str(pid), f'-iTCP@127.0.0.1:{port}', '-sTCP:LISTEN'],
        capture_output=True, text=True, timeout=2,
    )
    return result.returncode == 0 and '(LISTEN)' in result.stdout


@contextmanager
def nginx(directory, upstream, configure=None):
    end = time.monotonic() + 15
    while time.monotonic() < end:
        port = free_port()
        config = Path(directory) / 'nginx.conf'
        error_log = Path(directory) / 'error.log'
        error_log.unlink(missing_ok=True)
        config.write_text(configure(directory, upstream, port) if configure else f'''pid {directory}/nginx.pid;
error_log {directory}/error.log notice;
events {{ worker_connections 64; }}
http {{ access_log off;
client_body_temp_path {directory}/client_body;
proxy_temp_path {directory}/proxy;
fastcgi_temp_path {directory}/fastcgi;
uwsgi_temp_path {directory}/uwsgi;
scgi_temp_path {directory}/scgi;
server {{ listen 127.0.0.1:{port};
location / {{ proxy_pass http://127.0.0.1:{upstream}; proxy_http_version 1.1;
proxy_buffering off; proxy_read_timeout 60s; send_timeout 60s; }} }} }}
''')
        with process(['nginx', '-p', str(directory) + '/', '-c', str(config), '-g', 'daemon off;']) as (proxy, proxy_logs):
            while time.monotonic() < end and proxy.poll() is None:
                pidfile = Path(directory) / 'nginx.pid'
                try:
                    if int(pidfile.read_text().strip()) == proxy.pid and owns_listener(proxy.pid, port):
                        yield port
                        return
                except (FileNotFoundError, ProcessLookupError, ValueError):
                    pass
                time.sleep(.05)
            errors = error_log.read_text() if error_log.exists() else ''
            if 'Address already in use' not in errors:
                raise AssertionError(f'nginx failed to own loopback listener: {errors}; stderr={list(proxy_logs.queue)}')
    raise AssertionError('nginx could not bind an uncontended loopback port within 15s')


def probe_proxy(binary, directory):
    with listener(binary) as (server, logs):
        upstream = port_of(logs)
        with nginx(directory, upstream) as port:
            with connect(port, '/events') as sock:
                headers = event(sock)
                report('early-flush', True, 'progress frame arrived while completion was held')
                cache = [line.split(b':', 1)[1].strip().lower() for line in headers.split(b'\r\n')
                         if b':' in line and line.split(b':', 1)[0].strip().lower() == b'cache-control']
                report('cache-no-store', cache == [b'no-store'], repr(cache))
                with connect(port, '/events') as occupied:
                    occupied_headers, _ = first_response(occupied)
                    if b' 409 ' not in occupied_headers:
                        raise AssertionError(f'held slot not occupied: {occupied_headers!r}')
            released = reacquire(port)
            report('disconnect-slot-reacquisition', released, 'completion remains held; deadline 5s')
            if not released:
                print('UNTESTED private stream, stalled-reader and drain: slot not released', flush=True)
                return
            private, private_headers = acquire(port, '/private-events')
            if private is None:
                report('private-stream', False, 'slot not acquired within 5s')
            else:
                with private:
                    report('private-early-flush', True, 'progress frame arrived while completion was held')
                    private_cache = [line.split(b':', 1)[1].strip().lower()
                                     for line in private_headers.split(b'\r\n')
                                     if b':' in line and line.split(b':', 1)[0].strip().lower() == b'cache-control']
                    report('private-cache-no-store', private_cache == [b'no-store'], repr(private_cache))
                    with connect(port, '/events') as occupied:
                        occupied_headers, _ = first_response(occupied)
                        if not occupied_headers.split(b'\r\n', 1)[0].startswith(b'HTTP/1.1 409 '):
                            raise AssertionError(f'private stream did not hold slot: {occupied_headers!r}')
                report('private-disconnect-slot-reacquisition', reacquire(port, '/private-events'),
                       'completion remains held; deadline 5s')
            slow, slow_headers = acquire(port, '/flood')
            if slow is None:
                report('stalled-reader-bound', False, 'slot not acquired within 5s')
                return
            with slow:
                report('flood-cache-no-store', cache_policy(slow_headers) == [b'no-store'], repr(cache_policy(slow_headers)))
                try:
                    message = line_matching(logs, 'OVERFLOW', 5)
                    overflow = True
                    report('stalled-reader-bound', True, message)
                except AssertionError:
                    overflow = False
                    report('stalled-reader-bound', False, 'no overflow observed within 5s; queue bound not demonstrated')
                if overflow:
                    released_after_overflow = reacquire(port)
                    report('overflow-slot-release', released_after_overflow,
                           'slot reacquired while stalled client socket remained open')
            if not reacquire(port):
                report('drain-cleanup', False, 'slot remained occupied after stalled reader closed')
                return
            active, active_headers = acquire(port, '/private-events')
            if active is None:
                report('active-stream-drain', False, 'slot not acquired within 5s')
                return
            with active:
                report('drain-cache-no-store', cache_policy(active_headers) == [b'no-store'], repr(cache_policy(active_headers)))
                end = time.monotonic() + DEADLINE
                with connect(port, '/drain', remaining(end)) as control:
                    control_head, _ = first_response(control, end)
                    if not control_head.split(b'\r\n', 1)[0].startswith(b'HTTP/1.1 200 '):
                        raise AssertionError(f'drain control failed: {control_head!r}')
                try:
                    while True:
                        active.settimeout(remaining(end))
                        if not active.recv(4096):
                            break
                    closed = True
                except (TimeoutError, ConnectionResetError):
                    closed = False
                report('active-stream-drain', closed, 'observed EOF within 5s; not a completion guarantee' if closed else 'no clean EOF within 5s')
                try:
                    line_matching(logs, 'DRAIN_CALLBACK shutdown', max(0, end - time.monotonic()))
                    report('drain-cleanup-callback', True, 'shutdown callback observed')
                except AssertionError:
                    report('drain-cleanup-callback', False, 'shutdown callback not observed within 5s')


def probe_trap(binary):
    with listener(binary) as (server, logs):
        port = port_of(logs)
        with connect(port, '/events') as active:
            event(active)
            with connect(port, '/trap') as trigger:
                try:
                    trigger.recv(4096)
                except (ConnectionResetError, TimeoutError):
                    pass
            status = server.wait(timeout=DEADLINE)
            server.log_collector.join(timeout=DEADLINE)
            if server.log_collector.is_alive():
                raise AssertionError('trap stderr collector did not reach EOF')
            try:
                collateral = active.recv(4096) == b''
            except ConnectionResetError:
                collateral = True
            except TimeoutError:
                collateral = False
            diagnostic = list(logs.queue)
            report('trap-exit', status == 101, f'exit={status}')
            report('trap-stderr', any('blood trap: assertion_failed' in line for line in diagnostic), repr(diagnostic))
            report('trap-collateral', collateral, 'active stream connection lost' if collateral else 'stream remained open')


def probe(blood):
    with tempfile.TemporaryDirectory(prefix='bloodapi-stream-') as directory:
        binary = Path(directory) / 'stream-listener'
        blood('--frozen', 'build', 'triage_stream.main', '-o', str(binary), timeout=120)
        try:
            version = subprocess.run(['nginx', '-v'], capture_output=True, text=True, check=True, timeout=DEADLINE)
            print(f'target={platform.system()} {platform.machine()}; {version.stderr.strip()}', flush=True)
            probe_proxy(binary, directory)
        finally:
            probe_trap(binary)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive', type=Path)
    args = parser.parse_args()
    with candidate(args.archive) as blood:
        probe(blood)


if __name__ == '__main__':
    main()
