"""The macOS test machines: Tart virtual machines the UI tests and captures run in.

A base machine per macOS version is made once (tests/ui/vm/create). A run never starts the base: it
starts a throwaway clone and deletes it afterwards, so no run sees what another one left. Nothing
is shown on this Mac: the machines have no window, no sound and no share of the clipboard.

macOS allows two macOS guests at a time on one Mac, whoever starts them, so every checkout takes
one of two shared slots and further runs wait, and get one in the order they came.
"""

from __future__ import annotations

import fcntl
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
from contextlib import contextmanager, nullcontext
from pathlib import Path

HERE = Path(__file__).resolve().parent
# Pinned by content. macOS 27 needs the prepared image: since 27.3 only the machine's own console
# can allow UI automation without a prompt, and that image was prepared there.
IMAGES = {
    "27": "ghcr.io/cirruslabs/macos-golden-gate-base"
          "@sha256:c0d35e8553bbf76548ee27eaf7399b87520ce9774c21d1872cfac3c41dee79f6",
    "26": "ghcr.io/cirruslabs/macos-tahoe-vanilla"
          "@sha256:eeec54bfe1f076e27786c5d92b89187a05b1d109b5071eb2dcdf02d596e34640",
}
SYSTEMS = tuple(IMAGES)
SLOTS = 2
# The images' published account. The machines are reachable from this Mac only.
USER = PASSWORD = "admin"


RUNNING: set["Machine"] = set()
STOPPING = threading.Event()


class TimeLimit(SystemExit):
    """A machine was stopped because its run took too long."""


def stop_all() -> None:
    """Stops every machine this program runs; whatever waits for one then ends and cleans up."""
    STOPPING.set()
    for machine in list(RUNNING):
        machine.halt()


def wait_a_little() -> None:
    """Between two looks at a place another run holds. Ends the wait when this program is stopped."""
    if STOPPING.wait(2):
        raise SystemExit("stopped while it waited")


def base_name(system: str) -> str:
    return f"purser-ui-{system}"


def tart(*args: str, check: bool = True) -> subprocess.CompletedProcess:
    done = subprocess.run(["tart", *args], capture_output=True, text=True)
    if check and done.returncode != 0:
        raise SystemExit(f"tart {' '.join(args[:2])}: {(done.stderr or done.stdout).strip()[-800:]}")
    return done


def machines() -> dict[str, dict]:
    listed = json.loads(tart("list", "--source", "local", "--format", "json").stdout)
    return {machine["Name"]: machine for machine in listed}


def is_free(file) -> bool:
    """Takes the lock on an open file if nobody has it."""
    try:
        fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return True
    except OSError:
        return False


class Ticket:
    """A run's place in the queue for a machine, shared by every checkout and macOS version: a
    numbered file that the run keeps locked. The system lets go of the lock when the process ends,
    however it ends, so a run that was killed holds nobody up."""

    def __init__(self):
        # Nobody looks at the queue between a ticket's making and its lock.
        with self.looking():
            number = max((int(path.name) for path in self.tickets()), default=0) + 1
            self.path = self.folder() / f"{number:09d}"
            self.file = self.path.open("w")
            fcntl.flock(self.file, fcntl.LOCK_EX)

    @staticmethod
    def folder() -> Path:
        folder = Path(tempfile.gettempdir()) / "purser-ui-queue"
        folder.mkdir(exist_ok=True)
        return folder

    @classmethod
    @contextmanager
    def looking(cls):
        with (cls.folder() / "lock").open("w") as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            yield

    @classmethod
    def tickets(cls) -> list[Path]:
        return sorted(path for path in cls.folder().iterdir() if path.name.isdigit())

    def ahead(self) -> int:
        """How many runs came before this one and still wait."""
        return self.waiting(before=self.path.name)

    @classmethod
    def waiting(cls, before: str = "~") -> int:
        """How many runs wait, of those with a number lower than `before`."""
        waiting = 0
        with cls.looking():
            for path in cls.tickets():
                if path.name >= before:
                    break
                with path.open() as other:
                    if is_free(other):
                        path.unlink()  # its run is gone
                    else:
                        waiting += 1
        return waiting

    def give_back(self) -> None:
        with self.looking():
            self.path.unlink(missing_ok=True)
            self.file.close()


@contextmanager
def slot(say=lambda text: print(text, file=sys.stderr, flush=True)):
    """One of the Mac's two guest places, held until the block ends; runs that wait get one in the
    order they came. The system releases it when the process ends, however it ends."""
    files = [open(Path(tempfile.gettempdir()) / f"purser-ui-machine-{n}.lock", "w") for n in range(SLOTS)]
    try:
        ticket = Ticket()
        try:
            waiting = False
            while (ahead := ticket.ahead()) or not any(is_free(file) for file in files):
                if not waiting:
                    say("waiting: both test machines are taken; "
                        + {0: "this run is next", 1: "1 run is ahead"}.get(ahead, f"{ahead} runs are ahead"))
                    waiting = True
                wait_a_little()
        finally:
            ticket.give_back()
        yield
    finally:
        for file in files:
            file.close()


@contextmanager
def alone(file: Path, what: str):
    """Runs of one checkout on one macOS version share a result folder, so they take turns."""
    file.parent.mkdir(parents=True, exist_ok=True)
    with file.open("w") as held:
        waiting = False
        while True:
            try:
                fcntl.flock(held, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except OSError:
                if not waiting:
                    print(f"waiting: {what} is already running in this checkout", file=sys.stderr, flush=True)
                    waiting = True
            wait_a_little()
        yield


def remove_leftovers() -> None:
    """Deletes the clones of runs that were killed before they could."""
    for name in machines():
        prefix, _, pid = name.rpartition("-run-")
        if prefix.startswith("purser-ui-") and pid.isdigit():
            try:
                os.kill(int(pid), 0)
            except ProcessLookupError:
                tart("stop", "--timeout", "5", name, check=False)
                tart("delete", name, check=False)
            except PermissionError:
                pass


class Machine:
    """A running virtual machine and the ways into it."""

    def __init__(self, name: str, log: Path):
        self.name = name
        self.log = log
        self.address = ""
        self.process: subprocess.Popen | None = None
        self.tunnel: subprocess.Popen | None = None
        # ssh asks this script for the password; the images' account has no key.
        self.askpass = log.with_suffix(".askpass")
        self.is_too_late = False

    def halt(self) -> None:
        """Ends the machine at once, from any thread; whatever talks to it then fails."""
        try:
            subprocess.run(["tart", "stop", "--timeout", "2", self.name], capture_output=True, timeout=15)
        except subprocess.TimeoutExpired:
            pass
        if self.process and self.process.poll() is None:
            self.process.kill()

    def time_out(self) -> None:
        self.is_too_late = True
        self.halt()

    def start(self, *options: str) -> None:
        self.log.parent.mkdir(parents=True, exist_ok=True)
        self.askpass.write_text(f"#!/bin/sh\necho {PASSWORD}\n")
        self.askpass.chmod(0o700)
        self.process = subprocess.Popen(
            ["tart", "run", "--no-graphics", "--no-audio", "--no-clipboard", *options, self.name],
            stdout=self.log.open("w"), stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
            start_new_session=True)  # Control-C reaches this program, which then stops the machine
        RUNNING.add(self)
        if STOPPING.is_set() or self.is_too_late:
            self.halt()
        deadline = time.monotonic() + 180
        while time.monotonic() < deadline:
            if self.process.poll() is not None:
                raise SystemExit(f"{self.name} did not start: {self.log.read_text().strip()[-800:]}")
            self.address = tart("ip", self.name, check=False).stdout.strip()
            # A desktop session, not only a network: the tests need the person logged in.
            if self.address and self.run("pgrep -xq Dock", check=False, timeout=15).returncode == 0:
                return
            time.sleep(1)
        raise SystemExit(f"{self.name} had no desktop session after three minutes; see {self.log}")

    def ssh_command(self, *options: str) -> list[str]:
        return ["ssh", "-F", "/dev/null", "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
                "-o", "LogLevel=ERROR", "-o", "ConnectTimeout=5", "-o", "PubkeyAuthentication=no",
                "-o", "NumberOfPasswordPrompts=1", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=4", *options,
                f"{USER}@{self.address}"]

    def environment(self) -> dict[str, str]:
        return {**os.environ, "SSH_ASKPASS": str(self.askpass), "SSH_ASKPASS_REQUIRE": "force"}

    def run(self, script: str, check: bool = True, timeout: float | None = None,
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE) -> subprocess.CompletedProcess:
        try:
            done = subprocess.run([*self.ssh_command(), script], stdin=stdin, stdout=stdout,
                                  stderr=subprocess.PIPE, env=self.environment(), timeout=timeout)
        except subprocess.TimeoutExpired:
            if check:
                raise
            return subprocess.CompletedProcess(script, 255, b"", b"timed out")
        if check and done.returncode != 0:
            said = (done.stderr or b"") + (done.stdout or b"")
            raise SystemExit(f"{self.name}: {script.splitlines()[0][:80]}: {said.decode(errors='replace')[-1500:]}")
        return done

    def push(self, folder: Path, names: list[str], to: str) -> None:
        """Copies files and folders from this Mac, as tar keeps bundles and their signatures whole."""
        pack = subprocess.Popen(["tar", "-C", str(folder), "-cf", "-", *names], stdout=subprocess.PIPE,
                                env={**os.environ, "COPYFILE_DISABLE": "1"})
        self.run(f"mkdir -p '{to}' && tar -C '{to}' -xf -", stdin=pack.stdout)
        if pack.wait() != 0:
            raise SystemExit(f"could not copy {names} to {self.name}")

    def pull(self, path: str, to: Path) -> None:
        """Copies one file or folder of the machine into the folder `to`."""
        to.mkdir(parents=True, exist_ok=True)
        parent, _, name = path.rpartition("/")
        with tempfile.TemporaryFile() as packed:
            self.run(f"tar -C '{parent}' -cf - '{name}'", stdout=packed)
            packed.seek(0)
            subprocess.run(["tar", "-C", str(to), "-xf", "-"], stdin=packed, check=True)

    def forward(self, ports: dict[int, int]) -> None:
        """The machine's own loopback ports lead to this Mac's loopback: {machine: this Mac}."""
        options = ["-N", "-o", "ExitOnForwardFailure=yes"]
        for inside, outside in ports.items():
            options += ["-R", f"127.0.0.1:{inside}:127.0.0.1:{outside}"]
        self.tunnel = subprocess.Popen(self.ssh_command(*options), env=self.environment(),
                                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                       stderr=subprocess.PIPE, start_new_session=True)
        for port in ports:
            for _ in range(40):
                if self.tunnel.poll() is not None:
                    raise SystemExit(f"{self.name}: no tunnel: {self.tunnel.stderr.read().decode()[-500:]}")
                if self.run(f"nc -z 127.0.0.1 {port}", check=False, timeout=15).returncode == 0:
                    break
                time.sleep(0.25)
            else:
                raise SystemExit(f"{self.name}: nothing answers on the tunnel's port {port}")

    def stop(self) -> None:
        RUNNING.discard(self)
        if self.tunnel:
            self.tunnel.terminate()
        if self.process:
            tart("stop", "--timeout", "10", self.name, check=False)
            try:
                self.process.wait(20)
            except subprocess.TimeoutExpired:
                self.process.kill()
        self.askpass.unlink(missing_ok=True)


@contextmanager
def throwaway(system: str, log: Path, limit: float, label: str = "", has_place: bool = False):
    """A running clone of a base machine, deleted at the end. After `limit` seconds, not counting the
    wait for a place, the machine is stopped and TimeLimit raised: a run that hangs must not keep
    one of the Mac's two places. With `has_place` the caller holds the place. `label` tells apart two
    machines of one program."""
    with nullcontext() if has_place else slot():
        remove_leftovers()
        if base_name(system) not in machines():
            raise SystemExit(f"no macOS {system} test machine yet: tests/ui/vm/create {system}")
        name = f"{base_name(system)}{f'-{label}' if label else ''}-run-{os.getpid()}"
        tart("clone", base_name(system), name)
        machine = Machine(name, log)
        timer = threading.Timer(limit, machine.time_out)
        timer.daemon = True
        timer.start()
        try:
            machine.start()
            yield machine
            timer.cancel()
        except (Exception, SystemExit):
            # Without its machine every step fails, each in its own way.
            if not machine.is_too_late:
                raise
        finally:
            timer.cancel()
            machine.stop()
            tart("delete", name, check=False)
        if machine.is_too_late:
            raise TimeLimit(f"stopped after {limit / 60:g} minutes")
