"""Renovate-like updater for Shinyflakes that publishes `update/*` branches.

Every group is regenerated from a fresh base each run, committed by a bot
identity and pushed to `<prefix><group>`. A branch whose tree is unchanged is
left alone, so reruns don't churn. See docs/updates.md.
"""

from __future__ import annotations

import argparse
import fnmatch
import hashlib
import json
import os
import re
import shlex
import subprocess
import sys
import tomllib
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable

FLAKE = ".?submodules=1"
UPDATE_COMMENT_RE = re.compile(r"^\s*#\s*(?:update|renovate):\s*(.*?)\s*$")


def parse_attrs(text: str) -> dict[str, str]:
    """`key=value` pairs of an update comment; values may be shell-quoted."""
    return dict(kv.split("=", 1) for kv in shlex.split(text) if "=" in kv)


def comments_above(lines: list[str], i: int) -> list[str]:
    """Bodies of the `# update:` comments directly above line i, top to bottom."""
    found = []
    j = i - 1
    while j >= 0 and (m := UPDATE_COMMENT_RE.match(lines[j])):
        found.insert(0, m.group(1))
        j -= 1
    return found


def log(msg: str) -> None:
    print(msg, file=sys.stderr, flush=True)


def run(cmd: list[str], cwd: Path | None = None, check: bool = True, capture: bool = True) -> str:
    res = subprocess.run(cmd, cwd=cwd, text=True, capture_output=capture)
    if check and res.returncode != 0:
        out = (res.stdout or "") + (res.stderr or "")
        raise RuntimeError(f"{' '.join(cmd)} failed ({res.returncode}):\n{out[-3000:]}")
    return (res.stdout or "").strip() if capture else ""


def git(repo: Path, *args: str, check: bool = True) -> str:
    return run(["git", *args], cwd=repo, check=check)


# --------------------------------------------------------------------------
# versions


VERSION_RE = re.compile(r"^(\D*?)(\d+(?:\.\d+)*)(.*)$")


def shape(tag: str) -> tuple[str, int, str, tuple[int, ...]] | None:
    """Split a tag into (prefix, component count, suffix, numbers)."""
    m = VERSION_RE.match(tag)
    if not m:
        return None
    nums = tuple(int(x) for x in m.group(2).split("."))
    return m.group(1), len(nums), m.group(3), nums


def regex_version(pattern: re.Pattern[str], tag: str) -> tuple[int, ...] | None:
    m = pattern.match(tag)
    if not m:
        return None
    return tuple(int(g) if g is not None else 0 for g in m.groups())


def newest(current: str, candidates: list[str], allow_major: bool, tag_regex: str | None) -> str | None:
    """Highest candidate of the same shape as current, strictly newer.

    Without a tag_regex, a candidate must share the current tag's prefix,
    suffix and number of components, so `v1.2.3` never moves to `v1.3.0-rc1`
    or `1.3.0-alpine`.
    """
    if tag_regex:
        pat = re.compile(tag_regex)

        def key(t: str) -> tuple[int, ...] | None:
            return regex_version(pat, t)
    else:
        s = shape(current)
        if s is None:
            return None

        def key(t: str) -> tuple[int, ...] | None:
            c = shape(t)
            return c[3] if c and c[:3] == s[:3] else None

    cur = key(current)
    if cur is None:
        return None
    best, best_v = None, cur
    for t in candidates:
        v = key(t)
        if v is None or v <= best_v or (not allow_major and v[0] != cur[0]):
            continue
        best, best_v = t, v
    return best


# --------------------------------------------------------------------------
# data sources


def http_json(url: str) -> object:
    headers = {"User-Agent": "shinyflakes-update", "Accept": "application/json"}
    token = os.environ.get("GITHUB_TOKEN")
    if token and url.startswith("https://api.github.com/"):
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read())


def http_text(url: str) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": "shinyflakes-update"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode()


def latest_github_release(repo: str, current: str) -> str | None:
    tags = [r["tag_name"] for r in http_json(f"https://api.github.com/repos/{repo}/releases?per_page=50")  # type: ignore[index,union-attr]
            if not r.get("prerelease") and not r.get("draft")]
    return newest(current, tags, True, None)


def latest_go(module: str, current: str) -> str | None:
    escaped = re.sub(r"[A-Z]", lambda m: "!" + m.group(0).lower(), module)
    versions = http_text(f"https://proxy.golang.org/{escaped}/@v/list").split()
    return newest(current, versions, True, None)


def latest_git_ref(url: str, branch: str) -> str:
    out = run(["git", "ls-remote", "--exit-code", url, f"refs/heads/{branch}"])
    return out.split()[0]


class Registry:
    """skopeo wrapper; caches per run to stay friendly to rate limits."""

    def __init__(self) -> None:
        self._tags: dict[str, list[str]] = {}
        self._raw: dict[str, bytes] = {}

    def tags(self, repo: str) -> list[str]:
        if repo not in self._tags:
            out = run(["skopeo", "list-tags", "--retry-times", "3", f"docker://{repo}"])
            self._tags[repo] = json.loads(out)["Tags"]
        return self._tags[repo]

    def raw(self, ref: str) -> bytes:
        if ref not in self._raw:
            res = subprocess.run(["skopeo", "inspect", "--retry-times", "3", "--raw", f"docker://{ref}"],
                                 capture_output=True)
            if res.returncode != 0:
                raise RuntimeError(f"skopeo inspect {ref}: {res.stderr.decode()[-500:]}")
            self._raw[ref] = res.stdout
        return self._raw[ref]

    def digest(self, ref: str) -> str:
        # The digest of the raw top-level manifest is the index digest for
        # multi-arch images, which is what pins every platform at once.
        return "sha256:" + hashlib.sha256(self.raw(ref)).hexdigest()

    def platforms(self, ref: str) -> set[str]:
        doc = json.loads(self.raw(ref))
        if "manifests" in doc:
            return {
                f"{m['platform']['os']}/{m['platform']['architecture']}"
                for m in doc["manifests"]
                if m.get("platform", {}).get("os") not in (None, "unknown")
            }
        cfg = json.loads(run(["skopeo", "inspect", "--retry-times", "3", "--raw", "--config", f"docker://{ref}"]))
        return {f"{cfg.get('os', 'linux')}/{cfg.get('architecture', 'amd64')}"}


# --------------------------------------------------------------------------
# groups


@dataclass
class Group:
    name: str
    kind: str
    title: str
    apply: Callable[[Path], str | None]  # returns commit subject, or None if nothing to do
    details: list[str] = field(default_factory=list)


def sanitize(s: str) -> str:
    return re.sub(r"[^a-z0-9._-]+", "-", s.lower()).strip("-.")


def nix_build(repo: Path, attr: str) -> None:
    run(["nix", "build", "--no-link", f"{FLAKE}#{attr}"], cwd=repo)


# --- tack ------------------------------------------------------------------


def tack_groups(repo: Path, cfg: dict) -> list[Group]:
    if not cfg.get("enabled", True):
        return []
    pins = tomllib.loads((repo / ".tack/pins.toml").read_text())
    names = list(pins.get("inputs", {}).keys())
    wanted = cfg.get("groups", "all")
    if wanted != "all":
        names = [n for n in names if n in wanted]
    names = [n for n in names if n not in cfg.get("exclude", [])]
    after = cfg.get("after", {})
    groups = []
    for name in names:
        def apply(wt: Path, name: str = name) -> str | None:
            run(["tack", "update", name], cwd=wt)
            if not git(wt, "status", "--porcelain", "--untracked-files=no"):
                return None
            for cmd in after.get(name, {}).get("commands", []):
                run(cmd, cwd=wt)
            return f"chore(deps): tack update {name}"
        groups.append(Group(f"tack-{name}", "tack", f"tack group {name}", apply))
    return groups


# --- annotations -------------------------------------------------------------

ANNOTATION_RE = re.compile(
    r"#\s*(?:update|renovate):\s*(?P<attrs>[^\n]*)\n(?P<indent>\s*)(?P<key>\w+)\s*=\s*\"(?P<value>[^\"]+)\""
)


@dataclass
class Annotation:
    file: Path
    datasource: str
    dep: str
    branch: str | None
    key: str
    value: str


def find_annotations(repo: Path, paths: list[str]) -> list[Annotation]:
    found = []
    for base in paths:
        for f in sorted((repo / base).rglob("*.nix")):
            for m in ANNOTATION_RE.finditer(f.read_text()):
                attrs = parse_attrs(m.group("attrs"))
                if "datasource" not in attrs or "depName" not in attrs:
                    continue
                found.append(Annotation(f.relative_to(repo), attrs["datasource"], attrs["depName"],
                                        attrs.get("branch"), m.group("key"), m.group("value")))
    return found


def dep_slug(dep: str) -> str:
    parts = [p for p in re.sub(r"^https?://", "", dep).split("/") if p and not re.fullmatch(r"v\d+", p)]
    if parts and "." in parts[0]:
        parts = parts[1:]
    return sanitize("-".join(parts[-2:]))


def set_value(path: Path, key: str, old: str, new: str) -> None:
    text = path.read_text()
    pat = re.compile(rf"(#\s*(?:update|renovate):[^\n]*\n\s*{re.escape(key)}\s*=\s*\"){re.escape(old)}\"")
    text, n = pat.subn(lambda m: m.group(1) + new + '"', text, count=1)
    if n != 1:
        raise RuntimeError(f"could not rewrite {key} in {path}")
    path.write_text(text)


def annotation_groups(repo: Path, cfg: dict) -> list[Group]:
    if not cfg.get("enabled", True):
        return []
    by_dep: dict[tuple[str, str, str | None], list[Annotation]] = {}
    for a in find_annotations(repo, cfg.get("paths", ["packages"])):
        by_dep.setdefault((a.datasource, a.dep, a.branch), []).append(a)
    groups = []
    for (ds, dep, branch), anns in by_dep.items():
        if ds not in ("github-releases", "go", "git-refs"):
            log(f"warn: unsupported datasource {ds} for {dep}")
            continue

        def apply(wt: Path, ds: str = ds, dep: str = dep, branch: str | None = branch,
                  anns: list[Annotation] = anns) -> str | None:
            current = anns[0].value
            if ds == "github-releases":
                new = latest_github_release(dep, current)
            elif ds == "go":
                new = latest_go(dep, current)
            else:
                new = latest_git_ref(dep, branch or "main")
                new = None if new == current else new
            if not new:
                return None
            for a in anns:
                set_value(wt / a.file, a.key, a.value, new)
            pkgs = sorted({a.file.stem for a in anns})
            # update-hash also refreshes siblings sharing the new rev
            run(["nix", "run", f"{FLAKE}#update-hash", "--", pkgs[0]], cwd=wt)
            for p in pkgs:
                nix_build(wt, p)  # update-hash restores the hash on failure; a build is the real check
            shown = new[:12] if ds == "git-refs" else new
            return f"chore(deps): update {dep} to {shown}"

        name = ("src-" if ds != "go" else "go-") + dep_slug(dep)
        groups.append(Group(name, "source", f"{ds} {dep}", apply,
                            [f"{a.file}:{a.key}={a.value}" for a in anns]))
    return groups


# --- nix-update --------------------------------------------------------------


def package_name(path: Path) -> str:
    return path.parent.name if path.name == "package.nix" else path.stem


def nix_update_groups(repo: Path, cfg: dict) -> list[Group]:
    """Packages annotated `# update: nix-update [extra args]` above their version."""
    if not cfg.get("enabled", True):
        return []
    groups = []
    for base in cfg.get("paths", ["packages"]):
        for f in sorted((repo / base).rglob("*.nix")):
            lines = f.read_text().splitlines()
            for i, line in enumerate(lines):
                if not re.match(r"\s*version\s*=", line):
                    continue
                for body in comments_above(lines, i):
                    words = shlex.split(body)
                    if not words or words[0] != "nix-update":
                        continue
                    pkg = package_name(f)

                    def apply(wt: Path, pkg: str = pkg, extra: list[str] = words[1:]) -> str | None:
                        run(["nix-update", "--flake", "--build", *extra, pkg], cwd=wt)
                        if not git(wt, "status", "--porcelain", "--untracked-files=no"):
                            return None
                        diff = git(wt, "diff", "-U0")
                        m = re.search(r'^\+\s*version\s*=\s*"([^"]+)"', diff, re.M)
                        return f"chore(deps): update {pkg}" + (f" to {m.group(1)}" if m else "")

                    groups.append(Group(f"pkg-{sanitize(pkg)}", "nix-update", f"nix-update {pkg}", apply,
                                        [f"{f.relative_to(repo)}: {body}"]))
    return groups


# --- container images ----------------------------------------------------------

IMAGE_RE = re.compile(r'(\bimage\s*=\s*")([^"$\s]+)(")')


@dataclass
class ImageRef:
    file: Path
    repo: str
    tag: str
    digest: str | None
    inline: dict[str, str] = field(default_factory=dict)

    @property
    def ref(self) -> str:
        return f"{self.repo}:{self.tag}" + (f"@{self.digest}" if self.digest else "")


def parse_image(s: str) -> tuple[str, str, str | None] | None:
    if "://" in s or s.startswith("docker-archive:"):
        return None
    ref, _, digest = s.partition("@")
    name, sep, tag = ref.rpartition(":")
    if not sep or "/" in tag:
        return None
    return name, tag, digest or None


def image_slug(repo: str) -> str:
    parts = repo.split("/")
    if len(parts) > 1 and ("." in parts[0] or ":" in parts[0]):
        parts = parts[1:]
    if parts and parts[0] == "library":
        parts = parts[1:]
    return "image-" + sanitize("-".join(parts))


def find_images(repo: Path, cfg: dict) -> list[ImageRef]:
    excludes = [repo / p for p in cfg.get("exclude_paths", [])]
    found = []
    for base in cfg.get("paths", ["modules"]):
        for f in sorted((repo / base).rglob("*.nix")):
            if any(f.is_relative_to(e) for e in excludes):
                continue
            lines = f.read_text().splitlines()
            for i, line in enumerate(lines):
                for m in IMAGE_RE.finditer(line):
                    p = parse_image(m.group(2))
                    if p:
                        inline: dict[str, str] = {}
                        for body in comments_above(lines, i):
                            inline.update(parse_attrs(body))
                        found.append(ImageRef(f.relative_to(repo), *p, inline))
    return found


def truthy(v: str) -> bool:
    if v.lower() in ("true", "yes", "1"):
        return True
    if v.lower() in ("false", "no", "0"):
        return False
    raise ValueError(f"not a boolean: {v}")


def image_policy(cfg: dict, img: ImageRef) -> dict | None:
    """Global defaults from updates.toml, overridden by `# update:` above the image."""
    inline = img.inline
    unknown = set(inline) - {"enabled", "allow_major", "tag_regex", "platforms"}
    if unknown:
        raise ValueError(f"{img.file}: unknown image update keys {sorted(unknown)}")
    if "enabled" in inline:
        if not truthy(inline["enabled"]):
            return None
    elif any(re.search(pat, img.repo) for pat in cfg.get("disabled", [])):
        return None
    policy: dict = {"allow_major": cfg.get("allow_major", True), "tag_regex": None, "platforms": "keep"}
    if "allow_major" in inline:
        policy["allow_major"] = truthy(inline["allow_major"])
    if "tag_regex" in inline:
        re.compile(inline["tag_regex"])
        policy["tag_regex"] = inline["tag_regex"]
    if "platforms" in inline:
        policy["platforms"] = [p for p in inline["platforms"].split(",") if p]
    return policy


def image_groups(repo: Path, cfg: dict, registry: Registry) -> list[Group]:
    if not cfg.get("enabled", True):
        return []
    by_repo: dict[str, list[ImageRef]] = {}
    for img in find_images(repo, cfg):
        by_repo.setdefault(img.repo, []).append(img)
    groups = []
    for name, all_refs in sorted(by_repo.items()):
        policies = {id(r): image_policy(cfg, r) for r in all_refs}
        refs = [r for r in all_refs if policies[id(r)] is not None]
        if not refs:
            continue

        def apply(wt: Path, name: str = name, refs: list[ImageRef] = refs, policies: dict = policies) -> str | None:
            changes: dict[str, str] = {}
            for r in refs:
                if r.ref in changes:
                    continue
                policy = policies[id(r)]
                new_tag = newest(r.tag, registry.tags(name), policy["allow_major"], policy["tag_regex"])
                tag = new_tag or r.tag
                if new_tag is None and r.digest is None:
                    continue
                new_ref = f"{name}:{tag}"
                if r.digest is not None:
                    digest = registry.digest(new_ref)
                    if digest == r.digest:
                        continue
                    new_ref += f"@{digest}"
                old_platforms = registry.platforms(r.ref if r.digest is None else f"{name}@{r.digest}")
                new_platforms = registry.platforms(new_ref)
                required = {p for p in old_platforms if p.startswith("linux/")}
                if policy["platforms"] != "keep":
                    required = set(policy["platforms"])
                missing = required - new_platforms
                if missing:
                    log(f"skip {new_ref}: missing platforms {sorted(missing)}")
                    continue
                changes[r.ref] = new_ref
            if not changes:
                return None
            for r in refs:
                if r.ref in changes:
                    p = wt / r.file
                    text = p.read_text()
                    p.write_text(text.replace(f'"{r.ref}"', f'"{changes[r.ref]}"'))
            old, new = next(iter(changes.items()))
            old_t = old.split("@")[0].rsplit(":", 1)[1]
            new_t = new.split("@")[0].rsplit(":", 1)[1]
            if old_t != new_t:
                return f"chore(deps): update image {name} to {new_t}"
            return f"chore(deps): update image {name}:{new_t} digest"

        groups.append(Group(image_slug(name), "image", f"image {name}", apply,
                            sorted({f"{r.file}: {r.ref}" + (f"  {r.inline}" if r.inline else "") for r in refs})))
    return groups


# --------------------------------------------------------------------------
# driver


def discover(repo: Path, config: dict, registry: Registry) -> list[Group]:
    groups = (
        tack_groups(repo, config.get("tack", {}))
        + annotation_groups(repo, config.get("sources", {}))
        + nix_update_groups(repo, config.get("sources", {}))
        + image_groups(repo, config.get("images", {}), registry)
    )
    seen: dict[str, int] = {}
    for g in groups:  # keep branch names unique
        n = seen.get(g.name, 0)
        seen[g.name] = n + 1
        if n:
            g.name = f"{g.name}-{n}"
    return groups


def remote_branches(repo: Path, remote: str, prefix: str) -> dict[str, str]:
    out = git(repo, "ls-remote", "--heads", remote, f"refs/heads/{prefix}*")
    heads = {}
    for line in out.splitlines():
        sha, ref = line.split("\t")
        heads[ref.removeprefix("refs/heads/")] = sha
    return heads


def reset_to(repo: Path, base: str) -> None:
    git(repo, "checkout", "--quiet", "--force", "--detach", base)
    git(repo, "clean", "-ffdq")
    # .gitmodules URLs are relative to the remote and may change between bases
    git(repo, "submodule", "sync", "--recursive", "--quiet")
    git(repo, "submodule", "update", "--init", "--recursive", "--quiet")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--repo", type=Path, default=Path.cwd(),
                    help="dedicated clone to work in; its checkout is reset for every group")
    ap.add_argument("--remote", default="origin")
    ap.add_argument("--config", default="updates.toml", help="path inside the repo")
    ap.add_argument("--only", action="append", default=[], help="group name or glob (repeatable)")
    ap.add_argument("--kind", action="append", default=[], help="tack, source, nix-update, image")
    ap.add_argument("--list", action="store_true", help="list groups and exit")
    ap.add_argument("--dry-run", action="store_true", help="apply and commit locally, never push")
    ap.add_argument("--no-prune", action="store_true", help="keep update branches that became empty")
    ap.add_argument("--allow-dirty", action="store_true",
                    help="run in a checkout with local changes (they are discarded!)")
    args = ap.parse_args()
    repo = args.repo.resolve()

    if git(repo, "status", "--porcelain", "--untracked-files=no") and not args.allow_dirty:
        log(f"{repo} has local changes; use a dedicated clone (or --allow-dirty to discard them)")
        return 2

    git(repo, "fetch", "--quiet", "--prune", args.remote)
    bootstrap = tomllib.loads(git(repo, "show", f"{args.remote}/HEAD:{args.config}", check=False) or
                              git(repo, "show", f"{args.remote}/main:{args.config}"))
    bot = bootstrap.get("bot", {})
    base_branch = bot.get("base", "main")
    prefix = bot.get("branch_prefix", "update/")
    base = git(repo, "rev-parse", f"{args.remote}/{base_branch}")
    config = tomllib.loads(git(repo, "show", f"{base}:{args.config}"))
    bot = config.get("bot", bot)

    registry = Registry()
    if not args.list:
        reset_to(repo, base)
    else:
        git(repo, "checkout", "--quiet", "--force", "--detach", base)
    groups = discover(repo, config, registry)

    if args.only:
        groups = [g for g in groups if any(fnmatch.fnmatch(g.name, o) for o in args.only)]
    if args.kind:
        groups = [g for g in groups if g.kind in args.kind]

    if args.list:
        for g in groups:
            print(f"{prefix}{g.name}\t{g.kind}\t{g.title}")
            for d in g.details:
                print(f"    {d}")
        return 0

    heads = remote_branches(repo, args.remote, prefix)
    env_author = ["-c", f"user.name={bot.get('name', 'shinyflakes-bot')}",
                  "-c", f"user.email={bot.get('email', 'bot@localhost')}"]
    failed, pushed, unchanged, empty = [], [], [], []
    for g in groups:
        branch = prefix + g.name
        log(f"==> {branch}")
        try:
            reset_to(repo, base)
            subject = g.apply(repo)
            if subject is None or not git(repo, "status", "--porcelain", "--untracked-files=no"):
                log("    up to date")
                empty.append(branch)
                continue
            git(repo, "add", "--update")
            git(repo, *env_author, "commit", "--quiet", "--no-verify", "-m", subject,
                "-m", f"Generated by shinyflakes-update from {base[:12]}.")
            tree = git(repo, "rev-parse", "HEAD^{tree}")
            old = heads.get(branch)
            if old:
                git(repo, "fetch", "--quiet", args.remote, old, check=False)
                old_tree = git(repo, "rev-parse", f"{old}^{{tree}}", check=False)
                if old_tree == tree:
                    log(f"    {subject}: remote branch already has this tree")
                    unchanged.append(branch)
                    continue
            log(f"    {subject}")
            if args.dry_run:
                log("    (dry run, not pushed)\n" + git(repo, "show", "--stat", "--format=", "HEAD"))
            else:
                git(repo, "push", "--quiet", f"--force-with-lease=refs/heads/{branch}:{old or ''}",
                    args.remote, f"HEAD:refs/heads/{branch}")
            pushed.append(branch)
        except Exception as e:  # keep going; one broken group must not block the rest
            log(f"    FAILED: {e}")
            failed.append(branch)

    # A group that ran cleanly and found nothing means its branch landed or is obsolete.
    email = bot.get("email", "bot@localhost")
    for branch in empty:
        sha = heads.get(branch)
        if not sha or args.no_prune:
            continue
        git(repo, "fetch", "--quiet", args.remote, sha, check=False)
        author = git(repo, "log", "-1", "--format=%ae", sha, check=False)
        if author != email:
            log(f"keep {branch}: last commit is by {author or 'unknown'}, not the bot")
            continue
        log(f"prune {branch}" + (" (dry run)" if args.dry_run else ""))
        if not args.dry_run:
            git(repo, "push", "--quiet", f"--force-with-lease=refs/heads/{branch}:{sha}",
                args.remote, f":refs/heads/{branch}")

    git(repo, "checkout", "--quiet", "--force", "--detach", base)
    verb = "would push" if args.dry_run else "pushed"
    log(f"\n{verb} {len(pushed)}, unchanged {len(unchanged)}, up to date {len(empty)}, failed {len(failed)}")
    for b in failed:
        log(f"  failed: {b}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
