"""Isolate environment changes made by repository tests and their child processes."""

from __future__ import annotations

import contextlib
import ctypes
import os
from collections.abc import Iterator, Mapping
from contextvars import ContextVar
from unittest import mock


# Each nested restoration may create native empty values absent on outer entry.
_empty_history: ContextVar[set[str] | None] = ContextVar("empty_history", default=None)


def _empty_names() -> set[str]:
	return {name for name, value in os.environ.items() if value == ""}


def _sync_native_empty_values(previous: set[str]) -> None:
	"""Reconcile both ends of an empty-value transition with the process block."""
	# Some tests simulate other platforms through os.name and sys.platform.
	if not hasattr(ctypes, "WinDLL"):
		return

	# On Windows the CRT treats "" as deletion. A missing CRT entry can
	# therefore leave a native empty value behind after os.environ.clear().
	set_variable = ctypes.WinDLL("kernel32", use_last_error=True).SetEnvironmentVariableW
	set_variable.argtypes = (ctypes.c_wchar_p, ctypes.c_wchar_p)
	set_variable.restype = ctypes.c_int
	for name in previous | _empty_names():
		value = os.environ.get(name)
		if value or set_variable(name, value):
			continue
		error = ctypes.get_last_error()
		if value is None and error == 203:  # ERROR_ENVVAR_NOT_FOUND
			continue
		raise ctypes.WinError(error)


@contextlib.contextmanager
def patched_environment(values: Mapping[str, str], *, clear: bool = False) -> Iterator[None]:
	"""Make absence, empty and nonempty values observable by children at each boundary."""
	empty = _empty_history.get()
	if empty is None:
		empty = set()
	token = _empty_history.set(empty)
	try:
		empty.update(_empty_names())
		try:
			with mock.patch.dict(os.environ, {}, clear=clear):
				try:
					os.environ.update(values)
					empty.update(_empty_names())
					_sync_native_empty_values(empty)
					yield
				finally:
					# Include direct edits, even while unwinding a failing update.
					empty.update(_empty_names())
		finally:
			_sync_native_empty_values(empty)
	finally:
		_empty_history.reset(token)
