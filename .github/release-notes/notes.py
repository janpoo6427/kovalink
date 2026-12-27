"""Publish changes since the last confirmed Discord message. Manual runs only preview."""
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

TOOLS = Path(__file__).resolve().parents[2] / "tool"
sys.path.insert(0, str(TOOLS))
import play_release_notes as play

REPO = "janpoo6427/kovalink"
CHANNEL = "1583796266242932896"
PRODUCT = "KovaLink"
CURSOR = "automation/discord-last-published"
TOPICS = {
  "개발과 검증": r"^(?:시험|테스트|문서|lint|ruff|ci|docs?|tests?|fixup!|squash!)\b|^Discord 공지",
  "설정과 화면 갱신": r"설정.*(?:갱신|다시 읽|조회|요청|변경 사항을 확인)|화면.*초당|polling",
  "연결과 등록": r"VPN|LAN|네트워크|등록|페어링|인증서|연결|로그인|Wi-Fi|IP\b",
  "로드뷰와 내비게이션": r"로드뷰|내비|지도|카메라|경로|road.?view|navigation",
  "기기 설정": r"콤마|기기 설정|kovaweb|게이트웨이|gateway",
  "화면과 알림": r"화면|표시|메뉴|글씨|아이콘|경고|알림|디자인|\b(?:hud|ui|display)\b",
  "설치와 업데이트": r"설치|업데이트|배포|플레이|play|apk|android|ios",
  "기타 변경": r".",
}


def request(url, headers=None, payload=None, *, method=None, attachment=None):
  body = json.dumps(payload).encode() if payload else None
  content_type = "application/json"
  if attachment:
    boundary = os.urandom(20).hex()
    content_type = "multipart/form-data; boundary=" + boundary
    body = (f'--{boundary}\r\nContent-Disposition: form-data; name="payload_json"\r\nContent-Type: application/json\r\n\r\n'.encode()
            + body + f'\r\n--{boundary}\r\nContent-Disposition: form-data; name="files[0]"; filename="release-notes.txt"\r\n'
            'Content-Type: text/plain; charset=utf-8\r\n\r\n'.encode() + attachment.encode() + f'\r\n--{boundary}--\r\n'.encode())
  req = Request(url, data=body, method=method, headers={"User-Agent": "KovaLink-Release/1.0", "Content-Type": content_type, **(headers or {})})
  for attempt in range(3):
    try:
      with urlopen(req, timeout=25) as result:
        return json.load(result)
    except HTTPError as exc:
      if exc.code == 429 and attempt < 2:
        time.sleep(min(30, float(exc.headers.get("Retry-After", "3"))))
        continue
      raise SystemExit(f"Request to {req.host} failed (HTTP {exc.code})") from None
    except (OSError, ValueError):
      raise SystemExit(f"Request to {req.host} failed. Check the destination before retrying.") from None


def github(path, payload=None, method=None):
  return request(f"https://api.github.com/repos/{REPO}/{path}", {"Authorization": "Bearer " + os.environ["GH_TOKEN"]},
                 payload, method=method)


def subjects(before, after):
  span = f"{before}..{after}"
  version = re.search(r"^version:\s*([0-9]+\.[0-9]+\.[0-9]+)", play.git("show", f"{after}:pubspec.yaml"), re.MULTILINE)
  log = ("log", "--reverse", "--no-merges", "--format=%H%x09%s", span, "--")
  records = play.git(*log, *play.APP_PATHS).splitlines()
  commits = [tuple(record.split("\t", 1)) for record in records]
  translations = json.loads((TOOLS / "play_release_summaries.json").read_text(encoding="utf-8"))
  review = json.loads((TOOLS / "play_release_range_review.json").read_text(encoding="utf-8"))
  subjects = []
  for sha, title in commits:
    try:
      subjects.extend(play.reviewed_subjects([(sha, title)], translations))
    except RuntimeError:
      # A missing Play translation must not block a release-branch announcement.
      subjects.append(title)
  reviewed = play.range_subjects(before, commits, subjects, review)
  extra = play.git(*log, ".", *[":(exclude)" + p for p in play.APP_PATHS], ":!.github/release-notes/**",
                   ":!.github/workflows/discord-release-notes.yml", ":!tool/play_release*").splitlines()
  app_shas = {sha for sha, _ in commits}
  others = [line.split("\t", 1)[1] for line in extra if line.split("\t", 1)[0] not in app_shas]
  return reviewed + others, version[1] if version else ""


def git(*args, cwd=None):
  return subprocess.check_output(["git", *args], cwd=cwd, text=True).strip()


def modules(ref):
  # Read gitlinks from each snapshot, including paths outside the sparse checkout.
  links = {}
  for record in git("ls-tree", "-rz", ref).split("\0"):
    if record.startswith("160000 "):
      meta, path = record.split("\t", 1)
      links[path] = meta.split()[2]
  return links


def module_repo(ref, path):
  config = git("config", "--blob", f"{ref}:.gitmodules", "--get-regexp", r"^submodule\..*\.path$")
  key = next(line.split(" ", 1)[0] for line in config.splitlines() if line.partition(" ")[2] == path)
  url = git("config", "--blob", f"{ref}:.gitmodules", "--get", key[:-4] + "url")
  url = re.sub(r"^(?:https://github\.com/|\.\./\.\./)", "", url).removesuffix(".git")
  if not re.fullmatch(r"[\w-]+/[\w.-]+", url) or ".." in url:
    raise SystemExit("Unsupported submodule URL")
  return url


def dependency_changes(before, after):
  old, new = modules(before), modules(after)
  titles, links = [], []
  for path in sorted(old.keys() | new.keys()):
    start, end = old.get(path), new.get(path)
    if start == end:
      continue
    repo = module_repo(after if end else before, path)
    name = repo.split("/")[-1].removeprefix("kovapilot-")
    web = f"https://github.com/{repo}"
    previous_repo = module_repo(before, path) if start else None
    if not start or not end:
      action = "추가" if not start else "제거"
      titles.append(f"{name} 의존성 {action}")
      links.append(f"[{name} {action}](<{web}/tree/{end or start}>)")
      continue
    # Fetch only the two pinned histories, without checking out or running third-party code.
    with tempfile.TemporaryDirectory() as tmp:
      git("init", "-q", tmp)
      if previous_repo != repo:
        titles.append(f"{name} 소스 저장소 변경 ({previous_repo} → {repo})")
        git("fetch", "--quiet", "--no-tags", "--filter=tree:0", f"https://github.com/{previous_repo}.git", start, cwd=tmp)
      pins = [start, end] if previous_repo == repo else [end]
      git("fetch", "--quiet", "--no-tags", "--filter=tree:0", web + ".git", *pins, cwd=tmp)
      span = f"{start}..{end}"
      if git("merge-base", start, end, cwd=tmp) != start:
        titles.append(f"{name} 기준 버전 변경 · 되돌린 변경 포함")
      changes = git("log", "--no-merges", "--reverse", "--format=%s", span, cwd=tmp).splitlines()
      if not changes:
        titles.append(f"{name} 버전 변경 ({start[:8]} → {end[:8]})")
      for subject in changes:
        titles.append(f"{name} · {subject}")
      links.append(f"[{name} 변경 보기](<{web}/compare/{start}...{end}>)")
  return titles, links


def summarize(before, after):
  if not all(re.fullmatch("[a-f0-9]{40}", sha) for sha in (before, after)):
    raise SystemExit("Expected two full commit hashes")
  if before == after or git("merge-base", before, after) != before:
    raise SystemExit("Expected a forward release update")
  span = f"{before}..{after}"
  count = int(git("rev-list", "--count", span))
  titles, version = subjects(before, after)
  internal, links = dependency_changes(before, after)
  if not titles and not internal and not links:
    return "", None
  return render(internal + titles, count, version, before, after, links)


def headline(message):
  title = message.strip().split("\n", 1)[0]
  title = re.split(r"\s*(?:장푸님|janpoo(?:6427)?\b|[가-힣]{2,6}님\s*\d{1,2}/\d{1,2})", title, maxsplit=1, flags=re.I)[0].rstrip(" (·—-")
  title = re.sub(r"\((?:release|master)[^)]{0,30}(?:얹음|반영|적용)\)$", "", title)
  title = re.sub(r"[:：]\s*opendbc(?:_repo)?\s*(?:올림|갱신|핀).*$", "", title, flags=re.I)
  title = re.sub(r"\s+\(\d{1,2}/\d{1,2}\s+\d{1,2}:\d{2}.*$", "", title)
  title = re.sub(r"\s*\([^()]*(?:님|\d{1,2}/\d{1,2} \d{1,2}:)[^()]*\)", "", title)
  title = re.sub(r"\s*(?:\(?(?:master|release)(?:·master)? (?:얹음|반영)\)?)$", "", title)
  title = re.sub(r"\s*\(\s*\d{3,6}\s*\)$", "", title)
  title = re.sub(r"^(?:feat|fix|refactor|perf|chore)(?:\([^)]*\))?!?:\s*", "", title, flags=re.IGNORECASE)
  title = re.sub(r"\s*\(release[^)]*(?:얹음|반영|적용)\)\s*$", "", title, flags=re.I)
  title = re.sub(r"[^\s@]+@[^\s@]+\.[^\s@]+", "", title)
  title = re.sub(r"https?://\S+|[a-f0-9]{8,40}|\b\d{15,}\b", "", title)
  title = re.sub(r"[@<>\x00-\x1f\x7f*\x60|\\\[\]#]|~{2,}", " ", title)
  title = re.sub(r"바뀐 게 없으면 304|변경이 없으면 304", "변경된 경우에만 데이터를 받음", title)
  title = re.sub(r"\s*\((?:kova_[a-zA-Z0-9_]+|(?:master|release)[^)]*|[①-⑳][^)]*)\)", "", title)
  title = re.sub(r"\b[A-HJ-NPR-Z0-9]{17}\b", "", title)
  return " ".join(title.split())


def render(changes, count, version, before, after, links=()):
  groups = {topic: [] for topic in TOPICS}
  seen = set()
  module_titles = set()
  for change in changes:
    source, sep, subject = change.partition(" · ")
    module = bool(sep and re.fullmatch(r"[\w.-]+", source) and any(link.startswith(f"[{source} 변경 보기]") for link in links))
    change_text = subject if module else change
    title = headline(change_text.removesuffix(f" ({version})") if version else change_text)
    if not title or title in seen:
      continue
    # Keep the more specific module wording when a parent just repeats the same feature.
    if not module and "카메라 펌웨어" in title and re.sub(r"^(?:현대|기아) |(?:전방|전면) ", "", title) in module_titles:
      continue
    seen.add(title)
    if module:
      module_titles.add(re.sub(r"^(?:현대|기아) |(?:전방|전면) ", "", title))
    if re.search(r"^(?:시험|테스트|문서|lint|ruff|ci|docs?|tests?)\b|^옛 시험|^시험 핀|^검증:", title, re.I):
      topic = "개발과 검증"
    else:
      topic = next(name for name, pattern in TOPICS.items() if re.search(pattern, title, re.I))
    groups[topic].append(f"{title} ({source})" if module else title)

  label = f" {version}" if version else ""
  header = f"## {PRODUCT}{label} 업데이트 · {after[:8]}"
  footer = [*links, f"[전체 변경 보기 · 커밋 {count}개](<https://github.com/{REPO}/compare/{before}...{after}>)"]
  sections = [header]
  for topic, items in groups.items():
    if items:
      sections.append(f"**{topic}**\n" + "\n".join("- " + line for line in items))
  if not seen:
    sections.append("브랜치 병합 내용을 전체 변경 내역에서 확인하세요.")
  content = "\n\n".join([*sections, *footer])
  if len(content.encode("utf-16-le")) <= 4000:
    return content, None
  # One webhook message even for large releases. Keep all feature lines in the attachment.
  counts = [f"- {topic} · {len(items)}건" for topic, items in groups.items() if items]
  short = "\n".join([header, "", *counts, "", "기능별 상세 변경은 첨부 파일에서 확인하세요.", *footer])
  for topic, items in groups.items():
    if not items or topic == "개발과 검증":
      continue
    examples = [item for item in reversed(items) if re.search("[가-힣]", item)]
    example = min(examples or items, key=lambda s: (not re.search("추가|개선|고침|수정|복구|지원|최저 속도|변경|완화", s), len(s) > 90))
    candidate = short.replace(f"- {topic} · {len(items)}건", f"**{topic}** ({len(items)}건)\n- {example}", 1)
    if len(candidate.encode("utf-16-le")) <= 4000:
      short = candidate
  if len(short.encode("utf-16-le")) > 4000:
    short = "\n".join([header, *counts, footer[-1]])
  return short, content


def baseline():
  ref = github("git/matching-refs/heads/" + CURSOR)
  for item in ref:
    if item["ref"] == "refs/heads/" + CURSOR:
      return item["object"]["sha"]
  raise SystemExit("Missing publication checkpoint. Restore it from the last confirmed Discord comparison link.")


def confirmed_on_retry():
  if os.environ["GITHUB_RUN_ATTEMPT"] == "1":
    return False
  path = f"actions/runs/{os.environ['GITHUB_RUN_ID']}/jobs?filter=all&per_page=100"
  return any(step["name"] == "Post release notes" and step["conclusion"] == "success"
             for job in github(path)["jobs"] for step in job.get("steps", []))


def prepare():
  push = os.environ["GITHUB_EVENT_NAME"] == "push"
  before = baseline() if push else (os.getenv("BEFORE") or baseline())
  after = os.environ["GITHUB_SHA"] if push else (os.getenv("AFTER") or os.environ["GITHUB_SHA"])
  if before == after:
    print("Already published")
    return
  if not all(re.fullmatch("[0-9a-f]{40}", sha) for sha in (before, after)):
    raise SystemExit("Invalid release SHA")
  if push and git("merge-base", before, after) == after:
    print("Superseded by a published release")
    return
  if push and confirmed_on_retry():
    checkpoint_for(after)
    return
  content, attachment = summarize(before, after)
  if not content:
    print("No reportable changes")
    return
  Path(os.environ["GITHUB_STEP_SUMMARY"]).write_text((attachment or content) + "\n", encoding="utf-8")
  if push:
    packet = dict(before=before, after=after, content=content, attachment=attachment)
    Path(os.environ["RUNNER_TEMP"], "notes.json").write_text(json.dumps(packet), encoding="utf-8")
    with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as env:
      env.write("PUBLISH_NOTES=yes\n")


def record_success(after):
  ref = "heads/" + CURSOR
  result = github("git/refs/" + ref, {"sha": after, "force": False}, "PATCH")
  if result["object"]["sha"] != after:
    raise SystemExit("Check Discord delivery before retrying the cursor update")


def discord(publish):
  url = os.environ["DISCORD_WEBHOOK"].strip()
  if not re.fullmatch(r"https://discord\.com/api/(?:v\d+/)?webhooks/\d+/[\w-]+", url):
    raise SystemExit("Missing or malformed Discord webhook")
  hook = request(url)
  if hook["channel_id"] != CHANNEL or hook["type"] != 1 or hook["name"] != PRODUCT + " Release":
    raise SystemExit("Unexpected Discord webhook destination")
  print("Verified #updates")
  if not publish:
    return
  if os.environ["GITHUB_EVENT_NAME"] != "push" or os.environ["GITHUB_REF"] != "refs/heads/release":
    raise SystemExit("Publishing requires a release push")
  packet = json.loads(Path(os.environ["RUNNER_TEMP"], "notes.json").read_text())
  before, after = packet["before"], packet["after"]
  if after != os.environ["GITHUB_SHA"] or before != baseline():
    raise SystemExit("Publication range changed")
  payload = {"content": packet["content"], "allowed_mentions": {"parse": []}}
  message = request(url + "?wait=true", payload=payload, attachment=packet["attachment"])
  if message["channel_id"] != CHANNEL or not message["id"] or (packet["attachment"] and not message.get("attachments")):
    raise SystemExit("Discord did not confirm delivery")
  print("Delivered to #updates", message["id"], after)
  # The caller can retry the checkpoint independently if GitHub is unavailable.
  with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
    output.write(f"delivered={after}\n")


def checkpoint_for(after):
  if os.environ["GITHUB_EVENT_NAME"] != "push" or os.environ["GITHUB_REF"] != "refs/heads/release":
    raise SystemExit("Recording requires a release push")
  if after != os.environ["GITHUB_SHA"]:
    raise SystemExit("Unexpected delivered commit")
  before = baseline()
  if before == after:
    return
  if git("merge-base", before, after) != before:
    raise SystemExit("Refusing a backwards checkpoint")
  record_success(after)


if __name__ == "__main__":
  if sys.argv[1] == "prepare":
    prepare()
  elif sys.argv[1] == "checkpoint":
    checkpoint_for(os.environ["DELIVERED"])
  elif sys.argv[1] in ("verify", "publish"):
    discord(sys.argv[1] == "publish")
  else:
    raise SystemExit("Expected prepare, verify or publish")
