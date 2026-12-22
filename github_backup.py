"""Push reviewed AI-Driver refs atomically and compare remote object IDs."""
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
URL = "https://github.com/jzdlsT/AI-Driver.git"


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True,
                                   encoding="utf-8").strip()


INITIAL = "326824693124acb21686c736649e7ed971c4e82d"


def integrate_remote():
    """Join the reviewed README or an exact published copy of local sources."""
    # The initial README was incorporated in the local bilingual version.
    git("fetch", "--no-tags", "origin", "refs/heads/main")
    remote = git("rev-parse", "FETCH_HEAD")
    if not git("rev-list", "-1", remote, "--not", "main"):
        return
    if git("symbolic-ref", "HEAD") != "refs/heads/main":
        raise SystemExit("Switch to main to integrate the remote history.")
    if remote == INITIAL:
        intro = git("show", remote + ":README.md").split("\n", 1)[1]
        if (git("ls-tree", "--name-only", remote) != "README.md"
                or not intro or intro not in git("show", "main:README.md")):
            raise SystemExit("Review the initial README before joining histories.")
    else:
        # Never discard independent remote edits. Require a known local snapshot.
        tree = git("rev-parse", remote + "^{tree}")
        subject = git("show", "-s", "--format=%s", remote)
        known = git("log", "main", "--format=Publish AI-Driver snapshot %H %T").splitlines()
        if f"{subject} {tree}" not in known:
            raise SystemExit("Remote changes require manual review.")
    git("merge", "--allow-unrelated-histories", "--no-ff", "-s", "ours",
        "-m", "Join verified GitHub publication with local history", remote)


def backup():
    if Path(git("rev-parse", "--show-toplevel")).resolve() != ROOT:
        raise SystemExit("Run from the independent AI-Driver repository.")
    for flags in [[], ["--push"]]:
        if git("remote", "get-url", *flags, "--all", "origin") != URL:
            raise SystemExit("Unexpected origin. Check fetch and push URLs.")
    refs = ["refs/heads/main", "refs/heads/experiment/m1-feasibility"]
    refs.extend(git("for-each-ref", "--format=%(refname)", "refs/tags/v*").splitlines())
    if git("symbolic-ref", "HEAD") not in refs or git("status", "--porcelain"):
        raise SystemExit("Review and commit changes on a published branch first.")
    integrate_remote()
    expected = {ref: git("rev-parse", "--verify", ref) for ref in refs}
    git("push", "--atomic", "--set-upstream", "origin", *(f"{r}:{r}" for r in refs))
    remote = {ref: oid for oid, ref in (line.split() for line in
              git("ls-remote", "--refs", "origin", *refs).splitlines())}
    for ref, oid in expected.items():
        if remote.get(ref) != oid or git("rev-parse", "--verify", ref) != oid:
            raise SystemExit(f"Verification failed for {ref}")
        print(oid, ref)
    print("GitHub backup verified:", URL)


if __name__ == "__main__":
    try:
        backup()
    except (OSError, subprocess.CalledProcessError) as exc:
        print("Backup not verified:", exc, file=sys.stderr)
        sys.exit(1)
