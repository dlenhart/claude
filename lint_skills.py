#!/usr/bin/env python3
"""Validates the skills and agents in this repo. Only reads files; never runs a skill's code.

Usage: ./lint_skills.py [--strict] [skill_directory | agent_file.md ...]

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
AGENT_FILE_SUFFIX = ".md"
ERROR = "ERROR"
WARNING = "WARNING"

MAXIMUM_NAME_LENGTH = 64
MAXIMUM_DESCRIPTION_LENGTH = 1024
RECOMMENDED_BODY_LINES = 500
RESERVED_NAMES = {"synced"}
IGNORED_DIRECTORIES = {"node_modules", "__pycache__"}
# The layout every skill follows; CLAUDE.md explains what goes in each folder.
LAYOUT_DIRECTORIES = {"commands", "scripts", "templates"}
SCRIPT_SUFFIXES = {".sh", ".bash", ".zsh", ".py", ".rb", ".pl", ".js", ".mjs", ".ts"}
KNOWN_KEYS = {
    # Agent Skills standard
    "name", "description", "license", "compatibility", "metadata", "allowed-tools",
    # Claude Code extensions
    "when_to_use", "argument-hint", "arguments", "disable-model-invocation",
    "user-invocable", "disallowed-tools", "model", "effort", "context", "agent",
    "hooks", "paths", "shell",
}
KNOWN_AGENT_KEYS = {
    "name", "description", "tools", "disallowedTools", "model", "permissionMode", "skills",
    "hooks", "mcpServers", "memory", "color", "effort", "maxTurns", "isolation", "background",
    "initialPrompt",
}
# Model and tool names change between Claude Code releases, so an unknown one is a warning,
# not an error: it is usually a typo, but can be a name newer than these lists.
KNOWN_AGENT_MODELS = {"opus", "sonnet", "haiku", "fable", "inherit"}
FULL_MODEL_ID = re.compile(r"claude-[a-z0-9.-]+")
KNOWN_AGENT_TOOLS = {
    "Agent", "AskUserQuestion", "Bash", "Edit", "Glob", "Grep", "LSP", "Monitor", "MultiEdit",
    "NotebookEdit", "Read", "Skill", "Task", "TodoWrite", "WebFetch", "WebSearch", "Write",
}
MCP_TOOL_PREFIX = "mcp__"

KEBAB_CASE = re.compile(r"[a-z0-9]+(-[a-z0-9]+)*")
# Agent names are hyphenated kebab-case in backticks, e.g. `diff-reviewer`.
BACKTICKED_NAME = re.compile(r"`([a-z0-9]+(?:-[a-z0-9]+)+)`")
MENTIONS_AGENT = re.compile(r"\bagents?\b", re.IGNORECASE)
WHEN_TO_USE = re.compile(
    r"\b(when|whenever|triggers?|use (this|it|for|if|before|after|to))\b", re.IGNORECASE
)
FENCE = re.compile(r" {0,3}(`{3,}|~{3,})(.*)")
INLINE_CODE = re.compile(r"(`+)(?!`).*?(?<!`)\1(?!`)")
INLINE_LINK = re.compile(r"\]\(\s*(?:<([^>]+)>|([^\s()]+(?:\([^\s()]*\)[^\s()]*)*))")
REFERENCE_LINK = re.compile(r"^ {0,3}\[(?!\^)[^\]]+\]:\s*(?:<([^>]+)>|(\S+))", re.MULTILINE)
URL_SCHEME = re.compile(r"[a-zA-Z][a-zA-Z0-9+.-]*:")


class DefinitionParseError(Exception):
    """A SKILL.md or agent file cannot be parsed far enough to apply the rules."""


@dataclass(frozen=True)
class Finding:
    severity: str
    message: str


@dataclass(frozen=True)
class Skill:
    directory: Path
    frontmatter: dict
    body: str

    required_fields = ("name", "description")
    known_keys = KNOWN_KEYS

    @property
    def expected_name(self):
        return self.directory.name

    @property
    def name_source(self):
        return f"its folder '{self.directory.name}'"


@dataclass(frozen=True)
class Agent:
    path: Path
    frontmatter: dict
    body: str

    # tools and model are required so that full tool access and model inheritance are never
    # accidental: each agent states what it may do and what it runs on.
    required_fields = ("name", "description", "tools", "model")
    known_keys = KNOWN_AGENT_KEYS

    @property
    def expected_name(self):
        return self.path.stem

    @property
    def name_source(self):
        return f"its file name '{self.path.name}'"


@dataclass(frozen=True)
class Catalog:
    """What exists across the repo, for rules that check one definition against the others."""

    skill_names: frozenset
    agent_names: frozenset
    # Every skill's Markdown outside fenced code, used to see which agents a skill dispatches.
    skill_prose: str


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


def parse_frontmatter(path):
    """Returns (frontmatter, body) of a Markdown file, raising DefinitionParseError."""
    try:
        content = path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as error:
        raise DefinitionParseError(f"cannot read {path.name}: {error}") from error

    match = re.match(r"---[ \t]*\n(.*?)^---[ \t]*(?:\n|\Z)", content, re.DOTALL | re.MULTILINE)
    if match is None:
        raise DefinitionParseError("must start with frontmatter between two '---' lines")

    try:
        frontmatter = yaml.load(match.group(1), Loader=UniqueKeyLoader)
    except (yaml.YAMLError, ValueError) as error:
        reason = " ".join(str(error).split())
        raise DefinitionParseError(f"invalid YAML frontmatter: {reason}") from error

    if not isinstance(frontmatter, dict):
        raise DefinitionParseError("frontmatter must be a set of 'key: value' pairs")
    return frontmatter, content[match.end():]


def parse_skill(directory):
    """Reads a skill directory, raising DefinitionParseError if SKILL.md is unusable."""
    # Listing names catches "skill.md", which a case-insensitive filesystem would accept.
    if SKILL_FILE_NAME not in os.listdir(directory):
        raise DefinitionParseError(f"{SKILL_FILE_NAME} not found")
    return Skill(directory, *parse_frontmatter(directory / SKILL_FILE_NAME))


def parse_agent(path):
    """Reads an agent file, raising DefinitionParseError if it is unusable."""
    return Agent(path, *parse_frontmatter(path))


def read_text_field(definition, field):
    value = definition.frontmatter.get(field)
    return value.strip() if isinstance(value, str) else ""


def has_field_value(definition, field):
    """Text must be non-empty; a list, as agents allow for tools, must hold non-empty text."""
    value = definition.frontmatter.get(field)
    if isinstance(value, list):
        return bool(value) and all(isinstance(item, str) and item.strip() for item in value)
    return bool(read_text_field(definition, field))


def check_required_fields(definition):
    for field in definition.required_fields:
        if not has_field_value(definition, field):
            yield Finding(ERROR, f"'{field}' must be present and be non-empty text")


def check_name(definition):
    name = read_text_field(definition, "name")
    if not name:
        return
    if not KEBAB_CASE.fullmatch(name):
        yield Finding(ERROR, f"name '{name}' must be kebab-case")
    if len(name) > MAXIMUM_NAME_LENGTH:
        yield Finding(ERROR, f"name is {len(name)} characters (maximum: {MAXIMUM_NAME_LENGTH})")
    if name != definition.expected_name:
        yield Finding(ERROR, f"name '{name}' must match {definition.name_source}")


def check_reserved_name(skill):
    name = read_text_field(skill, "name")
    if name in RESERVED_NAMES:
        yield Finding(ERROR, f"name '{name}' is reserved")


def check_description(definition):
    description = read_text_field(definition, "description")
    if not description:
        return
    length = len(description)
    if length > MAXIMUM_DESCRIPTION_LENGTH:
        yield Finding(
            ERROR, f"description is {length} characters (maximum: {MAXIMUM_DESCRIPTION_LENGTH})"
        )
    if "<" in description or ">" in description:
        yield Finding(ERROR, "description must not contain angle brackets")
    if not WHEN_TO_USE.search(description) and not read_text_field(definition, "when_to_use"):
        yield Finding(WARNING, "description does not say when to use it")


def check_known_keys(definition):
    for key in definition.frontmatter:
        if key not in definition.known_keys:
            yield Finding(WARNING, f"unrecognized frontmatter key '{key}'")


def check_body(definition):
    if not definition.body.strip():
        yield Finding(ERROR, "body is empty")
    line_count = len(definition.body.splitlines())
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
    return INLINE_CODE.sub("", remove_fenced_code(markdown))


def remove_fenced_code(markdown):
    """Drops fenced code blocks but keeps inline code, which names agents in prose."""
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
    return "\n".join(prose_lines)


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
                f"'{path.name}' belongs in commands/, scripts/ or templates/, "
                f"not next to {SKILL_FILE_NAME}",
            )

    for path in sorted(skill.directory.rglob("*")):
        relative_path = path.relative_to(skill.directory)
        if len(relative_path.parts) < 2 or is_ignored(relative_path) or not path.is_file():
            continue
        if path.suffix in SCRIPT_SUFFIXES and relative_path.parts[0] != "scripts":
            yield Finding(WARNING, f"script {relative_path} belongs in scripts/")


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


def read_tool_names(agent):
    value = agent.frontmatter.get("tools")
    if isinstance(value, list):
        return [item.strip() for item in value if isinstance(item, str)]
    if not isinstance(value, str):
        return []
    # Split on commas outside parentheses, so "Bash(git add, git commit)" stays one tool.
    return [item.strip() for item in re.split(r",(?![^()]*\))", value) if item.strip()]


def check_agent_model(agent):
    model = read_text_field(agent, "model")
    if model and model not in KNOWN_AGENT_MODELS and not FULL_MODEL_ID.fullmatch(model):
        yield Finding(
            WARNING,
            f"model '{model}' is not a known alias ({', '.join(sorted(KNOWN_AGENT_MODELS))}) "
            "or a full model id",
        )


def check_agent_tools(agent):
    for tool in read_tool_names(agent):
        base_name = tool.split("(", 1)[0].strip()
        if base_name in KNOWN_AGENT_TOOLS or base_name.startswith(MCP_TOOL_PREFIX):
            continue
        yield Finding(WARNING, f"tool '{tool}' is not a known tool name")


def read_skill_prose(skill_directory):
    """Returns a skill's SKILL.md and commands/ Markdown, without fenced code."""
    paths = [skill_directory / SKILL_FILE_NAME]
    commands_directory = skill_directory / "commands"
    if commands_directory.is_dir():
        paths += sorted(commands_directory.rglob("*.md"))
    return "\n\n".join(
        remove_fenced_code(path.read_text(encoding="utf-8", errors="replace"))
        for path in paths if path.is_file()
    )


def check_agent_references(skill, catalog):
    """A skill that names a missing agent only fails when it runs, so catch the name here.

    A backticked, hyphenated name in a paragraph that mentions agents is taken to be an agent.
    That is a heuristic, so a miss is a warning.
    """
    known_names = catalog.agent_names | catalog.skill_names
    paragraphs = re.split(r"\n[ \t]*\n", read_skill_prose(skill.directory))
    mentioned_names = (
        name
        for paragraph in paragraphs if MENTIONS_AGENT.search(paragraph)
        for name in BACKTICKED_NAME.findall(paragraph)
    )
    for name in dict.fromkeys(mentioned_names):
        if name not in known_names:
            yield Finding(WARNING, f"'{name}' reads as an agent, but agents/{name}.md does not exist")


def check_agent_is_dispatched(agent, catalog):
    """CLAUDE.md puts a skill in front of every agent; an agent no skill names is unreachable."""
    if f"`{agent.expected_name}`" not in catalog.skill_prose:
        yield Finding(WARNING, "no skill names it in backticks, so no skill dispatches it")


# Strategy pattern: each rule takes a Skill or Agent and yields Findings. Register new rules here.
SKILL_RULES = (
    check_required_fields,
    check_name,
    check_reserved_name,
    check_description,
    check_known_keys,
    check_body,
    check_nested_skill_files,
    check_layout,
    check_links,
)
AGENT_RULES = (
    check_required_fields,
    check_name,
    check_description,
    check_known_keys,
    check_body,
    check_agent_model,
    check_agent_tools,
)
# Rules that also take the Catalog, to check a definition against the rest of the repo.
SKILL_CATALOG_RULES = (check_agent_references,)
AGENT_CATALOG_RULES = (check_agent_is_dispatched,)


def lint_definition(parse, rules, path, catalog=None, catalog_rules=()):
    try:
        definition = parse(path)
    except DefinitionParseError as error:
        return [Finding(ERROR, str(error))]
    findings = [finding for rule in rules for finding in rule(definition)]
    if catalog is not None:
        findings += [finding for rule in catalog_rules for finding in rule(definition, catalog)]
    return findings


def lint_skill(directory, catalog=None):
    """Returns every Finding for one skill directory; cross-repo rules run only with a Catalog."""
    return lint_definition(parse_skill, SKILL_RULES, directory, catalog, SKILL_CATALOG_RULES)


def lint_agent(path, catalog=None):
    """Returns every Finding for one agent file; cross-repo rules run only with a Catalog."""
    return lint_definition(parse_agent, AGENT_RULES, path, catalog, AGENT_CATALOG_RULES)


def build_catalog(skills_directory, agents_directory):
    skill_directories = find_skill_directories(skills_directory)
    return Catalog(
        skill_names=frozenset(directory.name for directory in skill_directories),
        agent_names=frozenset(path.stem for path in find_agent_files(agents_directory)),
        skill_prose="\n\n".join(read_skill_prose(directory) for directory in skill_directories),
    )


def find_skill_directories(skills_directory):
    if not skills_directory.is_dir():
        raise NotADirectoryError(f"{skills_directory} is not a directory")
    return sorted(
        path for path in skills_directory.iterdir()
        if path.is_dir() and not path.name.startswith(".")
    )


def find_agent_files(agents_directory):
    # A repo with no agents/ folder simply has no agents; install.sh treats it the same way.
    if not agents_directory.exists():
        return []
    if not agents_directory.is_dir():
        raise NotADirectoryError(f"{agents_directory} is not a directory")
    return sorted(
        path for path in agents_directory.iterdir()
        if path.is_file() and path.suffix == AGENT_FILE_SUFFIX and not path.name.startswith(".")
    )


def resolve_target(argument):
    """Returns ("skill", directory) or ("agent", file) for a command-line path."""
    # abspath gives "." a real folder name without following a skill's symlink.
    path = Path(os.path.abspath(argument))
    if path.name == SKILL_FILE_NAME:
        path = path.parent
    if path.is_dir():
        return "skill", path
    if path.is_file() and path.suffix == AGENT_FILE_SUFFIX:
        return "agent", path
    raise NotADirectoryError(f"{argument} is not a skill directory or an agent file")


def format_count(count, noun):
    return f"{count} {noun}" if count == 1 else f"{count} {noun}s"


def collect_targets(paths, skills_directory, agents_directory):
    if paths:
        return [resolve_target(path) for path in paths]
    return (
        [("skill", directory) for directory in find_skill_directories(skills_directory)]
        + [("agent", path) for path in find_agent_files(agents_directory)]
    )


def main(
    arguments=None,
    skills_directory=REPOSITORY_DIRECTORY / "skills",
    agents_directory=REPOSITORY_DIRECTORY / "agents",
):
    parser = argparse.ArgumentParser(description="Validate skills and agents.")
    parser.add_argument(
        "paths", nargs="*",
        help="skill directories or agent files (default: all in skills/ and agents/)",
    )
    parser.add_argument("--strict", action="store_true", help="fail on warnings too")
    options = parser.parse_args(arguments)

    try:
        targets = collect_targets(options.paths, skills_directory, agents_directory)
        # Built from the whole repo even when only some paths are linted.
        catalog = build_catalog(skills_directory, agents_directory)
    except OSError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2

    all_findings = []
    for kind, path in targets:
        if kind == "skill":
            findings, shown_path = lint_skill(path, catalog), path / SKILL_FILE_NAME
        else:
            findings, shown_path = lint_agent(path, catalog), path
        all_findings += findings
        if not findings:
            continue
        print(os.path.relpath(shown_path))
        for finding in findings:
            print(f"  {finding.severity:<7}  {finding.message}")
        print()

    skill_count = sum(kind == "skill" for kind, _ in targets)
    agent_count = len(targets) - skill_count
    error_count = sum(finding.severity == ERROR for finding in all_findings)
    warning_count = len(all_findings) - error_count
    print(
        f"{format_count(skill_count, 'skill')}, {format_count(agent_count, 'agent')} checked: "
        f"{format_count(error_count, 'error')}, {format_count(warning_count, 'warning')}"
    )
    return 1 if error_count or (options.strict and warning_count) else 0


if __name__ == "__main__":
    sys.exit(main())
