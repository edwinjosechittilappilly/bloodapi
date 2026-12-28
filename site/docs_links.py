"""Expose runnable example READMEs without copying their content into docs/."""

from pathlib import Path, PurePosixPath
import posixpath
import re
from urllib.parse import urlsplit

from mkdocs.structure.files import File

ROOT = Path(__file__).resolve().parents[1]
REPOSITORY = "https://github.com/edwinjosechittilappilly/bloodapi/blob/trunk/"
EXAMPLES = {
    "examples/typed-http.md": "examples/support-triage/typed-http/README.md",
    "examples/problem-details.md": "examples/support-triage/compat/problem_README.md",
    "examples/lifecycle.md": "examples/support-triage/lifecycle/README.md",
}
EXAMPLE_URLS = {source: rendered for rendered, source in EXAMPLES.items()}
# Repository guides use inline Markdown links; retain that convention in staged examples.
LINK = re.compile(r"\]\(([^)\s]+)\)")


def on_files(files, config):
    for target, source in EXAMPLES.items():
        files.append(File.generated(config, target, content=(ROOT / source).read_text(encoding="utf-8")))
    return files


def on_page_markdown(markdown, page, config, files):
    rendered = page.file.src_uri
    source = EXAMPLES.get(rendered, f"docs/{rendered}")
    known = {file.src_uri for file in files}

    def rewrite(match):
        link = urlsplit(match[1])
        if not link.path or link.scheme or link.netloc or link.path.startswith("/"):
            return match[0]
        target = posixpath.normpath(str(PurePosixPath(source).parent / link.path))
        fragment = f"#{link.fragment}" if link.fragment else ""
        doc_target = EXAMPLE_URLS.get(target, target.removeprefix("docs/") if target.startswith("docs/") else None)
        if doc_target in known:
            url = posixpath.relpath(doc_target, posixpath.dirname(rendered) or ".")
        elif (ROOT / target).exists():
            url = REPOSITORY + target
        else:
            return match[0]
        return f"]({url}{fragment})"

    return LINK.sub(rewrite, markdown)
