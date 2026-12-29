#!/usr/bin/env python3
"""The synthetic Purser server: Postgres, the released Purser and the stub, in containers.

    scripts/serve up [--profile review]     # start it, or say where it already is
    scripts/serve status [--json]
    scripts/serve check                     # sign in, read, listen and use every test control
    scripts/serve down

The default profile is one 50,000-row checking account. `review` is the household the server's own
screenshots use; it needs a checkout of the server (--server-repo or PURSER_SERVER_REPO). `new` is
a server nobody has set up; its stub is also a synthetic bank, and can make it new again.

Every checkout has its own containers and ports, all bound to 127.0.0.1. The seeded database is
kept in tests/ui/cache/, so only the first start imports it. Everything is synthetic.
"""

from __future__ import annotations

import argparse
import datetime as dt
import gzip
import hashlib
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
CACHE = ROOT / "tests" / "ui" / "cache"
PROFILES = ("suite", "review", "new")
COPIES = 2  # as many as test machines can run at once
RELEASE = re.search(r"^MARKETING_VERSION = (\S+)", (ROOT / "App/Config/Version.xcconfig").read_text(), re.M)[1]
PURSER_IMAGE = os.environ.get("PURSER_IMAGE", f"ghcr.io/mlamoure/purser:v{RELEASE}")
POSTGRES_IMAGE = "docker.io/library/postgres:17"
OLDEST_CLIENT = "2026.12.9"  # this release's own window (purser/admin/oauth.py)
HOST = "purser.suite.test"
PUBLIC_HOST = "purser-public.suite.test"
DB_PASSWORD = "purser-suite-only"  # a throwaway database on a private container network


def fail(message: str) -> None:
    raise SystemExit(f"serve: {message}")


def docker(*args: str, check: bool = True, input: bytes | None = None) -> subprocess.CompletedProcess:
    done = subprocess.run(["docker", *args], capture_output=True, input=input)
    if check and done.returncode != 0:
        fail(f"docker {' '.join(args[:3])}: {done.stderr.decode(errors='replace').strip()[-1500:]}")
    return done


def docker_ready() -> bool:
    return subprocess.run(["docker", "version"], capture_output=True).returncode == 0


def free_port() -> int:
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def wait_for(what: str, seconds: float, ready) -> None:
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if ready():
            return
        time.sleep(0.5)
    fail(f"{what} was not ready after {seconds:.0f} s")


def answers(url: str) -> bool:
    try:
        with urllib.request.urlopen(url, timeout=3) as answer:
            return answer.status == 200
    except (OSError, urllib.error.URLError):
        return False


def server_repo(given: str | None) -> Path:
    """A checkout of the server, whose README screenshots supply the review household."""
    places = [given or os.environ.get("PURSER_SERVER_REPO"), ROOT.parent / "purser",
              ROOT.parents[1] / "ref" / "purser"]
    for place in places:
        if place and (Path(place) / "tests/e2e/readme_screenshots.py").exists():
            return Path(place).resolve()
    fail("--profile review needs a checkout of the Purser server: --server-repo PATH")


class Server:
    """One profile's containers for this checkout."""

    def __init__(self, profile: str = "suite", copy: int = 0):
        self.profile = profile
        # Two checkouts, or two profiles, can run at the same time; so can two copies of a profile, for
        # two machines whose tests must not meet on one server.
        place = profile + (f"-{copy + 1}" if copy else "")
        name = "purser-ui-" + hashlib.sha256(f"{ROOT}:{place}".encode()).hexdigest()[:8]
        self.net, self.db, self.purser, self.stub = (f"{name}-{part}" for part in
                                                     ("net", "db", "purser", "stub"))
        self.state = ROOT / "build" / "server" / place
        self.info_file = self.state / "server.json"

    # ---- what is running ----

    def info(self) -> dict | None:
        """Where the running server is, or None when any part of it is not running."""
        if not self.info_file.exists():
            return None
        states = docker("inspect", "-f", "{{.State.Running}}", self.db, self.purser, self.stub,
                        check=False).stdout.decode().split()
        return json.loads(self.info_file.read_text()) if states == ["true"] * 3 else None

    def down(self) -> None:
        docker("rm", "-f", "-v", self.stub, self.purser, self.db, check=False)
        docker("network", "rm", self.net, check=False)
        shutil.rmtree(self.state, ignore_errors=True)

    # ---- the seed ----

    def seed_files(self) -> dict[str, Path]:
        """The cached database, named by everything it is made from. The review household is
        written around today's date, so it is made again each day."""
        key = hashlib.sha256((HERE / "seed.py").read_bytes())
        key.update(f"{PURSER_IMAGE}\0{self.profile}".encode())
        if self.profile == "review":
            key.update((HERE / "household.py").read_bytes() + (HERE / "registers.py").read_bytes()
                       + (HERE / "investments.py").read_bytes()
                       + dt.date.today().isoformat().encode())
        stem = f"{self.profile}-{key.hexdigest()[:16]}"
        return {part: CACHE / f"{stem}.{part}" for part in
                ("sql.gz", "roles.sql", "api-token", "encryption.key")}

    def restore(self, seed: dict[str, Path]) -> None:
        # The role that already exists (purser) makes one harmless error, so the roles are not
        # stopped by an error; the data is.
        psql = ["exec", "-i", self.db, "psql", "-q", "-U", "purser", "-d", "purser"]
        docker(*psql, input=seed["roles.sql"].read_bytes())
        docker(*psql, "-v", "ON_ERROR_STOP=1", input=gzip.decompress(seed["sql.gz"].read_bytes()))
        # A restored database has no statistics, and without them the first read of the
        # 50,000-row register takes over 30 s.
        docker(*psql, "-c", "ANALYZE")

    def setup_code(self) -> str:
        def code() -> str | None:
            logs = docker("logs", self.purser)
            for line in (logs.stdout + logs.stderr).decode(errors="replace").splitlines():
                if '"setup_code"' in line:
                    return json.loads(line[line.index("{"):])["setup_code"]
            return None
        wait_for("Purser's setup code", 120, code)
        return code()

    def fill(self, url: str, repo: Path | None) -> None:
        code = self.setup_code()
        log = self.state / "seed.log"
        steps = [[sys.executable, str(HERE / "seed.py"), "--url", url, "--setup-code", code,
                  "--out", str(self.state), "--profile", "" if self.profile == "suite" else self.profile]]
        if repo:
            steps.append([sys.executable, str(HERE / "household.py"), self.purser, url,
                          "--server-repo", str(repo)])
        with log.open("w") as out:
            for step in steps:
                env = {**os.environ, "PYTHONDONTWRITEBYTECODE": "1"}
                if subprocess.run(step, stdout=out, stderr=out, env=env).returncode != 0:
                    fail(f"seeding failed; see {log.relative_to(ROOT)}:\n" + log.read_text()[-1500:])

    def save(self, seed: dict[str, Path]) -> None:
        CACHE.mkdir(parents=True, exist_ok=True)
        for old in CACHE.glob(f"{self.profile}-*"):
            old.unlink()
        dump = docker("exec", self.db, "pg_dump", "-U", "purser", "-d", "purser").stdout
        seed["roles.sql"].write_bytes(
            docker("exec", self.db, "pg_dumpall", "-U", "purser", "--roles-only").stdout)
        for part in ("api-token", "encryption.key"):
            shutil.copy(self.state / part, seed[part])
        # Last, and moved into place whole: its presence says the seed is complete.
        partial = seed["sql.gz"].with_suffix(".partial")
        partial.write_bytes(gzip.compress(dump, 6))
        partial.rename(seed["sql.gz"])

    # ---- start ----

    def up(self, repo: str | None = None) -> dict:
        running = self.info()
        if running and self.has_current_stub():
            return running
        if self.profile == "new":
            return self.up_new()
        seed = self.seed_files()
        cached = all(path.exists() for path in seed.values())
        checkout = server_repo(repo) if self.profile == "review" and not cached else None
        self.down()
        self.state.mkdir(parents=True)
        print("serve: " + ("starting from the cached seed" if cached else
              "seeding a new ledger, which takes a few minutes the first time"), file=sys.stderr, flush=True)
        started = time.monotonic()
        with ThreadPoolExecutor() as pool:  # the database, the stub's image and the key at once
            stub_image = pool.submit(self.build_stub)
            key = pool.submit(self.encryption_key, seed if cached else None)
            self.start_database()
            if cached:
                self.restore(seed)
            url = self.start_purser(key.result())
            wait_for("Purser", 120, lambda: answers(url + "/auth/setup/status"))
            if cached:
                shutil.copy(seed["api-token"], self.state / "api-token")
            else:
                self.fill(url, checkout)
                self.save(seed)
            info = self.start_stub(stub_image.result(), url)
        info["seconds"] = round(time.monotonic() - started, 1)
        info["cached_seed"] = cached
        self.info_file.write_text(json.dumps(info, indent=2) + "\n")
        return info

    def up_new(self) -> dict:
        """Nothing is seeded. The stub comes first: Purser trusts the bank by the stub's authority."""
        self.down()
        self.state.mkdir(parents=True)
        started = time.monotonic()
        (self.state / "api-token").touch()
        self.start_database()
        info = self.start_stub(self.build_stub(), "")
        info["web"] = self.start_purser(self.encryption_key(None), "-e", "SSL_CERT_FILE=/bank-ca.pem",
                                        # Purser counts wrong codes in its memory, which making the
                                        # server new again does not reach: runs would lock each other out.
                                        "-e", "PURSER_LOGIN_FAILURE_RESET_SECONDS=0",
                                        "-v", f"{self.state / 'ca.pem'}:/bank-ca.pem:ro")
        wait_for("Purser", 120, lambda: answers(info["web"] + "/auth/setup/status"))
        (self.state / "setup-code").write_text(self.setup_code() + "\n")
        info["seconds"] = round(time.monotonic() - started, 1)
        info["cached_seed"] = False
        self.info_file.write_text(json.dumps(info, indent=2) + "\n")
        return info

    def stub_tag(self) -> str:
        content = b"".join(f.read_bytes() for f in sorted((HERE / "stub").iterdir()) if f.is_file())
        return f"purser-ui-stub:{hashlib.sha256(content).hexdigest()[:12]}"

    def has_current_stub(self) -> bool:
        """Whether the stub is this folder's: one from before a pull would obey its controls differently."""
        image = docker("inspect", "-f", "{{.Config.Image}}", self.stub, check=False).stdout.decode().strip()
        return image == self.stub_tag()

    def build_stub(self) -> str:
        context = HERE / "stub"
        tag = self.stub_tag()
        if docker("image", "inspect", tag, check=False).returncode != 0:
            docker("build", "-f", str(context / "Containerfile"), "-t", tag, str(context))
        return tag

    def encryption_key(self, seed: dict[str, Path] | None) -> str:
        key = (seed["encryption.key"].read_text() if seed else
               docker("run", "--rm", "--entrypoint", "purser", PURSER_IMAGE, "keygen").stdout.decode())
        path = self.state / "encryption.key"
        path.touch(mode=0o600)
        path.write_text(key.strip() + "\n")
        return key.strip()

    def start_database(self) -> None:
        docker("network", "create", self.net)
        docker("run", "-d", "--name", self.db, "--network", self.net, "--network-alias", "suite-db",
               "-e", "POSTGRES_USER=purser", "-e", f"POSTGRES_PASSWORD={DB_PASSWORD}",
               "-e", "POSTGRES_DB=purser", "--tmpfs", "/var/lib/postgresql/data", POSTGRES_IMAGE,
               # Nothing here outlives the container, so nothing has to reach a disk.
               "-c", "fsync=off", "-c", "synchronous_commit=off", "-c", "full_page_writes=off")
        # Over TCP: the image's first start answers on its socket only, before it restarts.
        wait_for("Postgres", 60, lambda: docker("exec", self.db, "pg_isready", "-U", "purser", "-h",
                                                "127.0.0.1", check=False).returncode == 0)

    def start_purser(self, key: str, *options: str) -> str:
        port = free_port()
        url = f"http://127.0.0.1:{port}"
        docker("run", "-d", "--name", self.purser, "--network", self.net, "--network-alias", "suite-purser",
               "-e", f"PURSER_DATABASE_URL=postgresql+psycopg://purser:{DB_PASSWORD}@suite-db:5432/purser",
               "-e", f"PURSER_ENCRYPTION_KEY={key}", "-e", "PURSER_DISABLE_SCHEDULER=true",
               "-e", f"PURSER_PUBLIC_URL={url}", "-p", f"127.0.0.1:{port}:8000", *options, PURSER_IMAGE)
        return url

    def start_stub(self, image: str, web: str) -> dict:
        (self.state / "api-token").chmod(0o600)
        port, public_port = free_port(), free_port()
        docker("run", "-d", "--name", self.stub, "--network", self.net, "--network-alias", HOST,
               "--user", f"{os.getuid()}:{os.getgid()}",
               "-e", f"PURSER_VERSION={RELEASE}", "-e", f"PURSER_OLDEST_CLIENT_VERSION={OLDEST_CLIENT}",
               "-e", "STUB_EVIDENCE=/state", "-e", f"STUB_NEW={int(self.profile == 'new')}",
               # For the one fixture the API cannot make: a recurring schedule's past occurrence.
               "-e", "PGHOST=suite-db", "-e", "PGUSER=purser", "-e", "PGDATABASE=purser",
               "-e", f"PGPASSWORD={DB_PASSWORD}", "-v", f"{self.state}:/state",
               "-p", f"127.0.0.1:{port}:8443", "-p", f"127.0.0.1:{public_port}:8444", image)
        control = self.state / "control-key"
        log = self.state / "stub.log"
        wait_for("the stub", 30, lambda: log.exists() and '"listening"' in log.read_text())
        fingerprint = (self.state / "ca.sha256").read_text().strip()
        return {
            "profile": self.profile,
            "release": RELEASE,
            "state": str(self.state),
            "web": web,  # the web app, on this Mac
            "https_port": port,
            "public_https_port": public_port,
            "control_key": control.read_text().strip(),
            # In a test machine, where the stub's names lead to its own loopback.
            "link": f"purser://connect?url=https://{HOST}:8443&fp=sha256:{fingerprint}",
            "public_link": f"purser://connect?url=https://{PUBLIC_HOST}:8444&trust=system",
            # On this Mac: the same certificate also names 127.0.0.1.
            "local_link": f"purser://connect?url=https://127.0.0.1:{port}&fp=sha256:{fingerprint}",
        }


def main() -> int:
    parser = argparse.ArgumentParser(prog="scripts/serve", description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=["up", "down", "status", "check"])
    parser.add_argument("--profile", choices=PROFILES, help="up: suite when not given; else all")
    parser.add_argument("--server-repo", help="a checkout of the Purser server (review household)")
    parser.add_argument("--json", action="store_true", help="print everything the test tools use")
    args = parser.parse_args()
    if not docker_ready():
        fail("no container engine is running. Start one, for example: colima start --cpus 4 --memory 8")
    if args.command == "down":
        for profile in [args.profile] if args.profile else PROFILES:
            for copy in range(COPIES):
                Server(profile, copy).down()
        return 0
    if args.command == "check":
        import check
        info = Server(args.profile or "suite").info() or fail("not running: scripts/serve up")
        check.check(info)
        return 0
    if args.command == "up":
        found = [Server(args.profile or "suite").up(args.server_repo)]
    else:
        found = [info for p in ([args.profile] if args.profile else PROFILES) if (info := Server(p).info())]
    if args.json:
        print(json.dumps(found, indent=2))
    elif not found:
        print("not running")
    else:
        for info in found:
            print(f"{info['profile']}: Purser {info['release']}, ready in {info['seconds']} s\n"
                  f"  web app          {info['web']}  (suite.admin@example.com, password in "
                  f"tests/ui/server/seed.py)\n"
                  f"  connection link  {info['local_link']}\n"
                  f"  in a test machine {info['link']}")
    return 0 if found or args.command == "status" else 1


if __name__ == "__main__":
    sys.exit(main())
