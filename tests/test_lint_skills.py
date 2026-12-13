import contextlib
import io
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
# Keeps a __pycache__ folder out of the repo root.
sys.dont_write_bytecode = True
import lint_skills

VALID_FRONTMATTER = "name: alpha\ndescription: Does things. Use when testing."
VALID_AGENT_FRONTMATTER = (
    "name: reviewer\ndescription: Reviews things. Use when testing.\ntools: Read, Grep\nmodel: haiku"
)


class LintSkillsTest(unittest.TestCase):
    def setUp(self):
        temporary_directory = tempfile.TemporaryDirectory()
        self.addCleanup(temporary_directory.cleanup)
        root = Path(temporary_directory.name).resolve()
        self.skills = root / "skills"
        self.agents = root / "agents"
        self.skill = self.skills / "alpha"
        self.skill.mkdir(parents=True)
        self.agent = self.agents / "reviewer.md"

    def lint(self, frontmatter=VALID_FRONTMATTER, body="Instructions.\n"):
        self.write(f"---\n{frontmatter}\n---\n{body}")
        return [f"{f.severity} {f.message}" for f in lint_skills.lint_skill(self.skill)]

    def lint_agent(self, frontmatter=VALID_AGENT_FRONTMATTER, body="Instructions.\n"):
        self.agents.mkdir(exist_ok=True)
        self.agent.write_text(f"---\n{frontmatter}\n---\n{body}", encoding="utf-8")
        return [f"{f.severity} {f.message}" for f in lint_skills.lint_agent(self.agent)]

    def write(self, content):
        (self.skill / "SKILL.md").write_text(content, encoding="utf-8")

    def assert_single(self, findings, severity, text):
        self.assertEqual(len(findings), 1, findings)
        self.assertTrue(findings[0].startswith(severity), findings)
        self.assertIn(text, findings[0])

    def assert_parse_error(self, text):
        findings = lint_skills.lint_skill(self.skill)
        self.assert_single([f"{f.severity} {f.message}" for f in findings], "ERROR", text)

    def run_main(self, *arguments):
        output = io.StringIO()
        with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
            exit_code = lint_skills.main(list(arguments), self.skills, self.agents)
        return exit_code, output.getvalue()

    def test_valid_skill(self):
        self.assertEqual(self.lint(), [])

    def test_windows_line_endings(self):
        content = f"---\n{VALID_FRONTMATTER}\n---\nBody\n".replace("\n", "\r\n")
        (self.skill / "SKILL.md").write_bytes(content.encode())
        self.assertEqual(lint_skills.lint_skill(self.skill), [])

    def test_missing_skill_file(self):
        self.assert_parse_error("not found")

    def test_wrong_case_skill_file(self):
        (self.skill / "skill.md").write_text("x", encoding="utf-8")
        self.assert_parse_error("not found")

    def test_not_utf8(self):
        (self.skill / "SKILL.md").write_bytes(b"\xff\xfe")
        self.assert_parse_error("cannot read")

    def test_missing_and_unclosed_frontmatter(self):
        for content in ("Just a body\n", "---\nname: alpha\n"):
            with self.subTest(content):
                self.write(content)
                self.assert_parse_error("must start with frontmatter")

    def test_invalid_yaml(self):
        self.assert_single(self.lint("name: [alpha"), "ERROR", "invalid YAML")
        self.assert_single(self.lint("date: 2026-13-45"), "ERROR", "invalid YAML")

    def test_non_mapping_frontmatter(self):
        self.assert_single(self.lint("- alpha"), "ERROR", "pairs")

    def test_duplicate_keys(self):
        self.assert_single(self.lint(VALID_FRONTMATTER + "\nname: alpha"), "ERROR", "duplicate key")
        nested = VALID_FRONTMATTER + "\nmetadata:\n  a: 1\n  a: 2"
        self.assert_single(self.lint(nested), "ERROR", "duplicate key")

    def test_required_fields(self):
        for value in ("", '""', "42"):
            with self.subTest(value):
                findings = self.lint(f"name: alpha\ndescription: {value}")
                self.assert_single(findings, "ERROR", "'description'")
        self.assert_single(self.lint("description: Use when testing."), "ERROR", "'name'")

    def test_kebab_case(self):
        for name in ("My_Skill", "a--b", "-a", "a-"):
            with self.subTest(name):
                findings = self.lint(f'name: "{name}"\ndescription: Use when testing.')
                self.assertTrue(any("kebab-case" in finding for finding in findings))

    def test_name_must_match_folder(self):
        findings = self.lint("name: beta\ndescription: Use when testing.")
        self.assert_single(findings, "ERROR", "match its folder")

    def test_name_length_boundary(self):
        for length, expected in ((64, 0), (65, 1)):
            self.skill = self.skills / ("a" * length)
            self.skill.mkdir()
            findings = self.lint(f"name: {'a' * length}\ndescription: Use when testing.")
            self.assertEqual(len(findings), expected, findings)

    def test_reserved_name(self):
        self.skill = self.skills / "synced"
        self.skill.mkdir()
        findings = self.lint("name: synced\ndescription: Use when testing.")
        self.assert_single(findings, "ERROR", "reserved")

    def test_description_length_boundary(self):
        for length, expected in ((1024, 0), (1025, 1)):
            description = "Use when ".ljust(length, "x")
            findings = self.lint(f"name: alpha\ndescription: {description}")
            self.assertEqual(len(findings), expected, findings)

    def test_description_angle_brackets(self):
        findings = self.lint("name: alpha\ndescription: Use when a <tag> appears.")
        self.assert_single(findings, "ERROR", "angle brackets")

    def test_missing_when_to_use(self):
        frontmatter = "name: alpha\ndescription: Formats reports."
        self.assert_single(self.lint(frontmatter), "WARNING", "when to use")
        self.assertEqual(self.lint(frontmatter + "\nwhen_to_use: For reports"), [])

    def test_unrecognized_key(self):
        findings = self.lint(VALID_FRONTMATTER + "\ndescripton: typo")
        self.assert_single(findings, "WARNING", "'descripton'")

    def test_claude_code_key_is_recognized(self):
        self.assertEqual(self.lint(VALID_FRONTMATTER + "\nuser-invocable: true"), [])

    def test_empty_body(self):
        self.assert_single(self.lint(body=" \n"), "ERROR", "body is empty")

    def test_body_length_boundary(self):
        self.assertEqual(self.lint(body="x\n" * 500), [])
        self.assert_single(self.lint(body="x\n" * 501), "WARNING", "501 lines")

    def test_nested_skill_file(self):
        (self.skill / "commands").mkdir()
        (self.skill / "commands" / "SKILL.md").touch()
        self.assert_single(self.lint(), "ERROR", "nested SKILL.md")

    def test_nested_skill_file_in_ignored_directory(self):
        (self.skill / "node_modules").mkdir()
        (self.skill / "node_modules" / "SKILL.md").touch()
        self.assertEqual(self.lint(), [])

    def test_layout_folders_are_accepted(self):
        for folder, name in (("commands", "run.md"), ("scripts", "run.sh"),
                             ("templates", "doc.md"), ("scripts/lib", "util.py")):
            (self.skill / folder).mkdir(parents=True, exist_ok=True)
            (self.skill / folder / name).touch()
        (self.skill / ".hidden").mkdir()
        (self.skill / "node_modules").mkdir()
        self.assertEqual(self.lint(), [])

    def test_file_next_to_skill_file(self):
        (self.skill / "notes.md").touch()
        self.assert_single(self.lint(), "WARNING", "'notes.md' belongs in commands/")

    def test_folder_outside_layout(self):
        for folder in ("docs", "hooks"):
            with self.subTest(folder):
                (self.skill / folder).mkdir()
                self.assert_single(
                    self.lint(), "WARNING", f"folder '{folder}' is not part of the skill layout"
                )
                (self.skill / folder).rmdir()

    def test_script_outside_scripts(self):
        (self.skill / "commands").mkdir()
        (self.skill / "commands" / "run.py").touch()
        self.assert_single(self.lint(), "WARNING", "script commands/run.py belongs in scripts/")

    def test_script_next_to_skill_file_warns_once(self):
        (self.skill / "run.sh").touch()
        self.assert_single(self.lint(), "WARNING", "'run.sh' belongs in")

    def test_broken_links(self):
        for link in ("[a](no.md)", "![a](no.png)", "[a](<no file.md>)", "[a]: no.md", "[a](no.md 'T')"):
            with self.subTest(link):
                self.assert_single(self.lint(body=link), "ERROR", "missing file")

    def test_valid_links(self):
        (self.skill / "templates").mkdir()
        (self.skill / "templates" / "my file.md").touch()
        (self.skill / "templates" / "file(1).md").touch()
        for link in (
            "[a](templates/my%20file.md#section)", "[a](<templates/my file.md>)",
            "[a](templates/file(1).md)", "[a](#section)",
            "[a](https://example.com/x)", "[a](mailto:a@example.com)", "[a](//example.com)",
        ):
            with self.subTest(link):
                self.assertEqual(self.lint(body=link), [])

    def test_links_leaving_skill(self):
        for link in ("[a](../other.md)", "[a](/etc/hosts)"):
            with self.subTest(link):
                self.assert_single(self.lint(body=link), "ERROR", "does not point into")

    def test_links_to_sibling_skill(self):
        sibling = self.skills / "beta"
        sibling.mkdir()
        (sibling / "SKILL.md").touch()
        (sibling / "guide.md").touch()
        self.assertEqual(self.lint(body="[a](../beta/SKILL.md) [b](../beta/guide.md)"), [])
        self.assert_single(self.lint(body="[a](../beta/no.md)"), "ERROR", "missing file")

    def test_links_to_non_skills_are_rejected(self):
        (self.skills / "notes.md").touch()
        (self.skills / "drafts").mkdir()
        (self.skills / "drafts" / "x.md").touch()
        for target in ("..", "../notes.md", "../drafts/x.md", "../absent/SKILL.md"):
            with self.subTest(target):
                self.assert_single(self.lint(body=f"[a]({target})"), "ERROR", "does not point into")

    def test_symlink_leaving_skill(self):
        (self.skill / "templates").mkdir()
        (self.skill / "templates" / "link.md").symlink_to(self.skills)
        self.assert_single(self.lint(body="[a](templates/link.md)"), "ERROR", "does not point into")

    def test_links_in_code_are_ignored(self):
        for body in ("`[a](no.md)`", "```\n[a](no.md)\n```", "````\n```\n[a](no.md)\n````", "~~~\n[a](no.md)\n~~~"):
            with self.subTest(body):
                self.assertEqual(self.lint(body=body), [])

    def test_links_after_code_are_checked(self):
        for code in ("```\ncode\n```", "```inline```"):
            with self.subTest(code):
                self.assert_single(self.lint(body=code + "\n[a](no.md)"), "ERROR", "missing file")

    def test_all_problems_are_reported(self):
        self.assertEqual(len(self.lint("name: Beta\ndescription: Formats.", "[a](no.md)")), 4)

    def test_main_exit_codes(self):
        self.lint()
        self.assertEqual(self.run_main()[0], 0)
        self.lint(VALID_FRONTMATTER + "\nextra: 1")
        self.assertEqual(self.run_main()[0], 0)
        self.assertEqual(self.run_main("--strict")[0], 1)
        self.lint(body="")
        exit_code, output = self.run_main()
        self.assertEqual(exit_code, 1)
        self.assertIn("1 skill, 0 agents checked: 1 error, 0 warnings", output)

    def test_main_paths(self):
        self.lint()
        (self.skills / "broken").mkdir()
        self.assertEqual(self.run_main()[0], 1)
        self.assertEqual(self.run_main(str(self.skill))[0], 0)
        self.assertEqual(self.run_main(str(self.skill / "SKILL.md"))[0], 0)
        self.assertEqual(self.run_main(str(self.skills / "absent"))[0], 2)

    def test_main_empty_and_missing_skills_directory(self):
        self.skill.rmdir()
        (self.skills / ".hidden").mkdir()
        self.assertEqual(self.run_main()[0], 0)
        (self.skills / ".hidden").rmdir()
        self.skills.rmdir()
        self.assertEqual(self.run_main()[0], 2)

    def test_valid_agent(self):
        self.assertEqual(self.lint_agent(), [])

    def test_agent_tools_as_list(self):
        frontmatter = VALID_AGENT_FRONTMATTER.replace("tools: Read, Grep", "tools: [Read, Grep]")
        self.assertEqual(self.lint_agent(frontmatter), [])
        frontmatter = VALID_AGENT_FRONTMATTER.replace("tools: Read, Grep", "tools: []")
        self.assert_single(self.lint_agent(frontmatter), "ERROR", "'tools'")

    def test_agent_requires_tools_and_model(self):
        for field in ("tools", "model"):
            with self.subTest(field):
                frontmatter = "\n".join(
                    line for line in VALID_AGENT_FRONTMATTER.splitlines()
                    if not line.startswith(field)
                )
                self.assert_single(self.lint_agent(frontmatter), "ERROR", f"'{field}'")

    def test_agent_name_must_match_file(self):
        frontmatter = VALID_AGENT_FRONTMATTER.replace("name: reviewer", "name: other")
        self.assert_single(self.lint_agent(frontmatter), "ERROR", "match its file name 'reviewer.md'")

    def test_agent_keys(self):
        self.assertEqual(self.lint_agent(VALID_AGENT_FRONTMATTER + "\ndisallowedTools: Bash"), [])
        findings = self.lint_agent(VALID_AGENT_FRONTMATTER + "\nargument-hint: x")
        self.assert_single(findings, "WARNING", "'argument-hint'")

    def test_agent_parse_errors_and_empty_body(self):
        self.agents.mkdir()
        self.agent.write_text("No frontmatter\n", encoding="utf-8")
        findings = [f.message for f in lint_skills.lint_agent(self.agent)]
        self.assertEqual(len(findings), 1)
        self.assertIn("must start with frontmatter", findings[0])
        self.assert_single(self.lint_agent(body=" \n"), "ERROR", "body is empty")

    def test_main_lints_agents(self):
        self.lint()
        self.lint_agent()
        (self.agents / "LICENSE").write_text("not an agent", encoding="utf-8")
        exit_code, output = self.run_main()
        self.assertEqual(exit_code, 0)
        self.assertIn("1 skill, 1 agent checked", output)
        self.lint_agent("name: reviewer\ndescription: Use when testing.")
        exit_code, output = self.run_main(str(self.agent))
        self.assertEqual(exit_code, 1)
        self.assertIn("0 skills, 1 agent checked: 2 errors", output)

    def test_main_rejects_non_agent_file(self):
        (self.skills / "notes.txt").touch()
        self.assertEqual(self.run_main(str(self.skills / "notes.txt"))[0], 2)

    def test_main_agents_path_is_not_a_directory(self):
        self.lint()
        self.agents.touch()
        self.assertEqual(self.run_main()[0], 2)


    def test_agent_model(self):
        for model in ("opus", "inherit", "claude-sonnet-5-5"):
            with self.subTest(model):
                frontmatter = VALID_AGENT_FRONTMATTER.replace("model: haiku", f"model: {model}")
                self.assertEqual(self.lint_agent(frontmatter), [])
        frontmatter = VALID_AGENT_FRONTMATTER.replace("model: haiku", "model: opsu")
        self.assert_single(self.lint_agent(frontmatter), "WARNING", "model 'opsu'")

    def test_agent_tools(self):
        for tools in ("Read, Grep, Bash(git add, git commit)", "[Read, mcp__server__tool]"):
            with self.subTest(tools):
                frontmatter = VALID_AGENT_FRONTMATTER.replace("tools: Read, Grep", f"tools: {tools}")
                self.assertEqual(self.lint_agent(frontmatter), [])
        frontmatter = VALID_AGENT_FRONTMATTER.replace("tools: Read, Grep", "tools: Reed, Grep")
        self.assert_single(self.lint_agent(frontmatter), "WARNING", "tool 'Reed'")

    def test_skill_naming_a_missing_agent(self):
        self.lint_agent()
        self.lint(body="Dispatch the `reviewer` agent.\n")
        self.assertEqual(self.run_main()[0], 0)
        body = "Dispatch the `code-reviewer` agent.\n\nRun `git-status` first.\n"
        self.lint(body=body)
        exit_code, output = self.run_main("--strict")
        self.assertEqual(exit_code, 1)
        self.assertIn("'code-reviewer' reads as an agent", output)
        self.assertNotIn("git-status", output)

    def test_agent_names_in_commands_and_sibling_skills_count(self):
        self.agent = self.agents / "diff-reviewer.md"
        self.lint_agent(VALID_AGENT_FRONTMATTER.replace("name: reviewer", "name: diff-reviewer"))
        (self.skill / "commands").mkdir()
        (self.skill / "commands" / "run.md").write_text(
            "Then dispatch the `diff-reviewer` agent and `beta-skill`.\n", encoding="utf-8"
        )
        self.lint()
        exit_code, output = self.run_main("--strict")
        self.assertEqual(exit_code, 1)
        self.assertIn("'beta-skill' reads as an agent", output)
        sibling = self.skills / "beta-skill"
        sibling.mkdir()
        (sibling / "SKILL.md").write_text(
            "---\nname: beta-skill\ndescription: Use when testing.\n---\nBody\n", encoding="utf-8"
        )
        exit_code, output = self.run_main("--strict")
        self.assertEqual(exit_code, 0, output)

    def test_agent_no_skill_dispatches(self):
        self.lint()
        self.lint_agent()
        exit_code, output = self.run_main("--strict")
        self.assertEqual(exit_code, 1)
        self.assertIn("no skill names it", output)
        self.lint(body="```\nDispatch `reviewer`.\n```\n")
        self.assertEqual(self.run_main("--strict")[0], 1)
        self.lint(body="Dispatch `reviewer`.\n")
        self.assertEqual(self.run_main("--strict")[0], 0)

    def test_cross_repository_rules_need_a_catalog(self):
        self.assertEqual(self.lint(body="Dispatch the `missing-agent` agent.\n"), [])

if __name__ == "__main__":
    unittest.main()
