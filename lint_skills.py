#!/usr/bin/env python3
"""Validates the skills in this repo. Only reads files; never runs a skill's code.

Usage: ./lint_skills.py [--strict] [skill_directory ...]

Exit codes: 0 = passed, 1 = problems found, 2 = the linter could not run.
"""

import argparse
import os
import re
import sys
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import unquote

try:
    import yaml
except ModuleNotFoundError:
    print(
        "PyYAML is required. Run: python3 -m pip install -r requirements-dev.txt",
        file=sys.stderr,
    )
    sys.exit(2)

REPOSITORY_DIRECTORY = Path(__file__).resolve().parent
SKILL_FILE_NAME = "SKILL.md"
ERROR = "ERROR"
WARNING = "WARNING"

MAXIMUM_NAME_LENGTH = 64
MAXIMUM_DESCRIPTION_LENGTH = 1024
RECOMMENDED_BODY_LINES = 500
RESERVED_NAMES = {"synced"}
IGNORED_DIRECTORIES = {"node_modules", "__pycache__"}
# The layout every skill follows; CLAUDE.md explains what goes in each folder.
LAYOUT_DIRECTORIES = {"commands", "scripts", "hooks", "templates"}
EXECUTABLE_DIRECTORIES = {"scripts", "hooks"}
SCRIPT_SUFFIXES = {".sh", ".bash", ".zsh", ".py", ".rb", ".pl", ".js", ".mjs", ".ts"}
KNOWN_KEYS = {
    # Agent Skills standard
    "name", "description", "license", "compatibility", "metadata", "allowed-tools",
    # Claude Code extensions
    "when_to_use", "argument-hint", "arguments", "disable-model-invocation",
    "user-invocable", "disallowed-tools", "model", "effort", "context", "agent",
    "hooks", "paths", "shell",
}

KEBAB_CASE = re.compile(r"[a-z0-9]+(-[a-z0-9]+)*")
WHEN_TO_USE = re.compile(
    r"\b(when|whenever|triggers?|use (this|it|for|if|before|after|to))\b", re.IGNORECASE
)
FENCE = re.compile(r" {0,3}(`{3,}|~{3,})(.*)")
INLINE_CODE = re.compile(r"(`+)(?!`).*?(?<!`)\1(?!`)")
INLINE_LINK = re.compile(r"\]\(\s*(?:<([^>]+)>|([^\s()]+(?:\([^\s()]*\)[^\s()]*)*))")
REFERENCE_LINK = re.compile(r"^ {0,3}\[(?!\^)[^\]]+\]:\s*(?:<([^>]+)>|(\S+))", re.MULTILINE)
URL_SCHEME = re.compile(r"[a-zA-Z][a-zA-Z0-9+.-]*:")


class SkillParseError(Exception):
    """SKILL.md cannot be parsed far enough to apply the rules."""


@dataclass(frozen=True)
class Finding:
    severity: str
    message: str


@dataclass(frozen=True)
class Skill:
    directory: Path
    frontmatter: dict
    body: str


class UniqueKeyLoader(yaml.SafeLoader):
    """YAML silently keeps the last duplicate key; this loader rejects duplicates."""

    def construct_mapping(self, node, deep=False):
        seen_keys = set()
        for key_node, _ in node.value:
            key = (key_node.tag, str(key_node.value))
            if key in seen_keys:
                raise yaml.constructor.ConstructorError(
                    None, None, f"duplicate key '{key_node.value}'", key_node.start_mark
                )
            seen_keys.add(key)
        return super().construct_mapping(node, deep=deep)


def parse_skill(directory):
    """Reads a skill directory, raising SkillParseError if SKILL.md is unusable."""
    # Listing names catches "skill.md", which a case-insensitive filesystem would accept.
    if SKILL_FILE_NAME not in os.listdir(directory):
        raise SkillParseError(f"{SKILL_FILE_NAME} not found")

    try:
        content = (directory / SKILL_FILE_NAME).read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as error:
        raise SkillParseError(f"cannot read {SKILL_FILE_NAME}: {error}") from error

    match = re.match(r"---[ \t]*\n(.*?)^---[ \t]*(?:\n|\Z)", content, re.DOTALL | re.MULTILINE)
    if match is None:
        raise SkillParseError("must start with frontmatter between two '---' lines")

    try:
        frontmatter = yaml.load(match.group(1), Loader=UniqueKeyLoader)
    except (yaml.YAMLError, ValueError) as error:
        reason = " ".join(str(error).split())
        raise SkillParseError(f"invalid YAML frontmatter: {reason}") from error

    if not isinstance(frontmatter, dict):
        raise SkillParseError("frontmatter must be a set of 'key: value' pairs")
    return Skill(directory, frontmatter, content[match.end():])


def read_text_field(skill, field):
    value = skill.frontmatter.get(field)
    return value.strip() if isinstance(value, str) else ""


def check_required_fields(skill):
    for field in ("name", "description"):
        if not read_text_field(skill, field):
            yield Finding(ERROR, f"'{field}' must be present and be non-empty text")


def check_name(skill):
    name = read_text_field(skill, "name")
    if not name:
        return
    if not KEBAB_CASE.fullmatch(name):
        yield Finding(ERROR, f"name '{name}' must be kebab-case")
    if len(name) > MAXIMUM_NAME_LENGTH:
        yield Finding(ERROR, f"name is {len(name)} characters (maximum: {MAXIMUM_NAME_LENGTH})")
    if name != skill.directory.name:
        yield Finding(ERROR, f"name '{name}' must match its folder '{skill.directory.name}'")
    if name in RESERVED_NAMES:
        yield Finding(ERROR, f"name '{name}' is reserved")


def check_description(skill):
    description = read_text_field(skill, "description")
    if not description:
        return
    length = len(description)
    if length > MAXIMUM_DESCRIPTION_LENGTH:
        yield Finding(
            ERROR, f"description is {length} characters (maximum: {MAXIMUM_DESCRIPTION_LENGTH})"
        )
    if "<" in description or ">" in description:
        yield Finding(ERROR, "description must not contain angle brackets")
    if not WHEN_TO_USE.search(description) and not read_text_field(skill, "when_to_use"):
        yield Finding(WARNING, "description does not say when to use the skill")


def check_known_keys(skill):
    for key in skill.frontmatter:
        if key not in KNOWN_KEYS:
            yield Finding(WARNING, f"unrecognized frontmatter key '{key}'")


def check_body(skill):
    if not skill.body.strip():
        yield Finding(ERROR, "body is empty")
    line_count = len(skill.body.splitlines())
    if line_count > RECOMMENDED_BODY_LINES:
        yield Finding(
            WARNING, f"body is {line_count} lines (recommended: at most {RECOMMENDED_BODY_LINES})"
        )


def check_nested_skill_files(skill):
    for path in sorted(skill.directory.rglob(SKILL_FILE_NAME)):
        relative_path = path.relative_to(skill.directory)
        is_ignored = not IGNORED_DIRECTORIES.isdisjoint(relative_path.parts)
        if len(relative_path.parts) > 1 and not is_ignored:
            yield Finding(ERROR, f"nested {SKILL_FILE_NAME} at {relative_path}")


def remove_code(markdown):
    """Drops code so example links inside it are not checked."""
    prose_lines = []
    open_fence = None
    for line in markdown.splitlines():
        fence = FENCE.match(line)
        if open_fence is None and fence is None:
            prose_lines.append(line)
            continue
        if open_fence is None:
            # Backticks after the marker mean inline code, not a fence.
            if fence[1][0] == "`" and "`" in fence[2]:
                prose_lines.append(line)
                continue
            open_fence = fence[1]
            continue
        if fence and fence[1].startswith(open_fence) and not fence[2].strip():
            open_fence = None
    return INLINE_CODE.sub("", "\n".join(prose_lines))


def is_inside_sibling_skill(path, skill_directory):
    """Skills may link to each other, but not to loose files that install.sh never links."""
    skills_directory = skill_directory.parent
    if not path.is_relative_to(skills_directory):
        return False
    parts = path.relative_to(skills_directory).parts
    return bool(parts) and (skills_directory / parts[0] / SKILL_FILE_NAME).is_file()


def is_ignored(relative_path):
    return any(part in IGNORED_DIRECTORIES or part.startswith(".") for part in relative_path.parts)


def check_layout(skill):
    for path in sorted(skill.directory.iterdir()):
        if path.name.startswith(".") or path.name in IGNORED_DIRECTORIES:
            continue
        if path.is_dir() and path.name not in LAYOUT_DIRECTORIES:
            yield Finding(
                WARNING,
                f"folder '{path.name}' is not part of the skill layout "
                f"({', '.join(sorted(LAYOUT_DIRECTORIES))})",
            )
        elif path.is_file() and path.name != SKILL_FILE_NAME:
            yield Finding(
                WARNING,
                f"'{path.name}' belongs in commands/, scripts/, hooks/ or templates/, "
                f"not next to {SKILL_FILE_NAME}",
            )

    for path in sorted(skill.directory.rglob("*")):
        relative_path = path.relative_to(skill.directory)
        if len(relative_path.parts) < 2 or is_ignored(relative_path) or not path.is_file():
            continue
        if path.suffix in SCRIPT_SUFFIXES and relative_path.parts[0] not in EXECUTABLE_DIRECTORIES:
            yield Finding(WARNING, f"script {relative_path} belongs in scripts/ or hooks/")


def check_links(skill):
    prose = remove_code(skill.body)
    matches = INLINE_LINK.findall(prose) + REFERENCE_LINK.findall(prose)
    root = skill.directory.resolve()

    for target in dict.fromkeys(bracketed or plain for bracketed, plain in matches):
        if URL_SCHEME.match(target) or target.startswith("//"):
            continue
        path = unquote(re.split(r"[?#]", target, maxsplit=1)[0])
        if not path:
            continue
        linked_path = (root / path).resolve()
        is_allowed = linked_path.is_relative_to(root) or is_inside_sibling_skill(linked_path, root)
        if not is_allowed:
            yield Finding(ERROR, f"link does not point into this skill or another skill: {target}")
        elif not linked_path.exists():
            yield Finding(ERROR, f"links to missing file {target}")


# Strategy pattern: each rule takes a Skill and yields Findings. Register new rules here.
RULES = (
    check_required_fields,
    check_name,
    check_description,
    check_known_keys,
    check_body,
    check_nested_skill_files,
    check_layout,
    check_links,
)


def lint_skill(directory):
    """Returns every Finding for one skill directory."""
    try:
        skill = parse_skill(directory)
    except SkillParseError as error:
        return [Finding(ERROR, str(error))]
    return [finding for rule in RULES for finding in rule(skill)]


def find_skill_directories(skills_directory):
    if not skills_directory.is_dir():
        raise NotADirectoryError(f"{skills_directory} is not a directory")
    return sorted(
        path for path in skills_directory.iterdir()
        if path.is_dir() and not path.name.startswith(".")
    )


def resolve_skill_directory(argument):
    # abspath gives "." a real folder name without following a skill's symlink.
    path = Path(os.path.abspath(argument))
    if path.name == SKILL_FILE_NAME:
        path = path.parent
    if not path.is_dir():
        raise NotADirectoryError(f"{argument} is not a skill directory")
    return path


def format_count(count, noun):
    return f"{count} {noun}" if count == 1 else f"{count} {noun}s"


def main(arguments=None, skills_directory=REPOSITORY_DIRECTORY / "skills"):
    parser = argparse.ArgumentParser(description="Validate skills.")
    parser.add_argument("paths", nargs="*", help="skill directories (default: all in skills/)")
    parser.add_argument("--strict", action="store_true", help="fail on warnings too")
    options = parser.parse_args(arguments)

    try:
        directories = (
            [resolve_skill_directory(path) for path in options.paths]
            or find_skill_directories(skills_directory)
        )
    except OSError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2

    all_findings = []
    for directory in directories:
        findings = lint_skill(directory)
        all_findings += findings
        if not findings:
            continue
        print(os.path.relpath(directory / SKILL_FILE_NAME))
        for finding in findings:
            print(f"  {finding.severity:<7}  {finding.message}")
        print()

    error_count = sum(finding.severity == ERROR for finding in all_findings)
    warning_count = len(all_findings) - error_count
    print(
        f"{format_count(len(directories), 'skill')} checked: "
        f"{format_count(error_count, 'error')}, {format_count(warning_count, 'warning')}"
    )
    return 1 if error_count or (options.strict and warning_count) else 0


if __name__ == "__main__":
    sys.exit(main())
