#!/usr/bin/env python3
"""Every command and option explains itself in --help."""
from __future__ import annotations

import argparse
import importlib.machinery
import importlib.util
import unittest
from pathlib import Path

BRIDGE_PATH = Path(__file__).resolve().parent.parent / "bin" / "quibbit-bridge"


def load_bridge_module():
    loader = importlib.machinery.SourceFileLoader("quibbit_bridge_help", str(BRIDGE_PATH))
    spec = importlib.util.spec_from_loader("quibbit_bridge_help", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


def walk(parser, path=()):
    """Yield (path, parser) for the root parser and every (sub)command parser."""
    yield path, parser
    for action in parser._actions:
        if isinstance(action, argparse._SubParsersAction):
            for name, child in action.choices.items():
                yield from walk(child, path + (name,))


class HelpTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.parser = load_bridge_module().build_parser()

    def test_every_command_has_a_description(self):
        for path, parser in walk(self.parser):
            if not path:
                continue
            with self.subTest(command=" ".join(path)):
                self.assertTrue(parser.description, f"{' '.join(path)} has no description")

    def test_every_option_and_argument_has_help(self):
        for path, parser in walk(self.parser):
            for action in parser._actions:
                if isinstance(action, (argparse._SubParsersAction, argparse._HelpAction)):
                    continue
                with self.subTest(command=" ".join(path) or "quibbit-bridge", option=action.dest):
                    self.assertTrue(action.help, f"{' '.join(path)}: {action.dest} has no help")

    def test_every_command_is_listed_with_its_summary(self):
        for path, parser in walk(self.parser):
            for action in parser._actions:
                if not isinstance(action, argparse._SubParsersAction):
                    continue
                for choice in action._choices_actions:
                    with self.subTest(command=" ".join(path + (choice.dest,))):
                        self.assertTrue(choice.help, f"{' '.join(path + (choice.dest,))} has no summary")


if __name__ == "__main__":
    unittest.main(verbosity=2)
