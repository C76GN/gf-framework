"""Isolate environment changes made by repository tests and their child processes."""

from __future__ import annotations

import contextlib
import ctypes
import os
from collections.abc import Iterator, Mapping
from unittest import mock


def _restore_empty_variables() -> None:
	"""Keep the native environment consistent with Python's mapping after a test patch."""
	# Cross-platform fixtures patch os.name and sys.platform inside the test.
	# The child still inherits the native environment of the actual host.
	if not hasattr(ctypes, "WinDLL"):
		return

	# On Windows the CRT removes a variable when assigned "". Python's mapping
	# still contains it, but a child inheriting the actual environment loses it.
	set_variable = ctypes.WinDLL("kernel32", use_last_error=True).SetEnvironmentVariableW
	set_variable.argtypes = (ctypes.c_wchar_p, ctypes.c_wchar_p)
	set_variable.restype = ctypes.c_int
	for name, value in os.environ.items():
		if value == "" and not set_variable(name, ""):
			raise ctypes.WinError(ctypes.get_last_error())


@contextlib.contextmanager
def patched_environment(values: Mapping[str, str], *, clear: bool = False) -> Iterator[None]:
	"""Patch the process for a test, restoring inherited empty values even on exceptions."""
	try:
		with mock.patch.dict(os.environ, values, clear=clear):
			_restore_empty_variables()
			yield
	finally:
		_restore_empty_variables()
