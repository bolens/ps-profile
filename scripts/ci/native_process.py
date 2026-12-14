# cspell:ignore Toolhelp ulonglong creationflags killpg
"""Own complete subprocess trees, including children surviving their parent."""
import ctypes
from ctypes import wintypes
import os
import signal
import subprocess


class WindowsJob:
    """A suspended process joins a kill-on-close job before it can spawn children."""
    def __init__(self):
        self.api = ctypes.WinDLL('kernel32', use_last_error=True)
        handle, pointer, dword = wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD
        signatures = {
            'CreateJobObjectW': ([pointer, wintypes.LPCWSTR], handle),
            'SetInformationJobObject': ([handle, ctypes.c_int, pointer, dword], wintypes.BOOL),
            'QueryInformationJobObject': ([handle, ctypes.c_int, pointer, dword, pointer], wintypes.BOOL),
            'AssignProcessToJobObject': ([handle, handle], wintypes.BOOL),
            'CloseHandle': ([handle], wintypes.BOOL),
            'OpenProcess': ([dword, wintypes.BOOL, dword], handle),
            'WaitForSingleObject': ([handle, dword], dword),
            'CreateToolhelp32Snapshot': ([dword, dword], handle),
            'OpenThread': ([dword, wintypes.BOOL, dword], handle),
            'ResumeThread': ([handle], dword),
        }
        for name, (arguments, result) in signatures.items():
            function = getattr(self.api, name)
            function.argtypes, function.restype = arguments, result
        class Limits(ctypes.Structure):
            _fields_ = [('process_time', ctypes.c_longlong), ('job_time', ctypes.c_longlong),
                ('flags', dword), ('minimum', ctypes.c_size_t), ('maximum', ctypes.c_size_t),
                ('active_limit', dword), ('affinity', ctypes.c_size_t), ('priority', dword), ('scheduling', dword)]
        class Extended(ctypes.Structure):
            _fields_ = [('basic', Limits), ('io', ctypes.c_ulonglong * 6),
                ('process_memory', ctypes.c_size_t), ('job_memory', ctypes.c_size_t),
                ('peak_process', ctypes.c_size_t), ('peak_job', ctypes.c_size_t)]
        limits = Extended()
        limits.basic.flags = 0x2000  # JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        self.handle = self.api.CreateJobObjectW(None, None)
        if not self.handle:
            raise ctypes.WinError(ctypes.get_last_error())
        if not self.api.SetInformationJobObject(self.handle, 9, ctypes.byref(limits), ctypes.sizeof(limits)):
            error = ctypes.get_last_error()
            self.close()
            raise ctypes.WinError(error)

    def attach(self, process):
        if not self.api.AssignProcessToJobObject(self.handle, int(process._handle)):
            raise ctypes.WinError(ctypes.get_last_error())
        class Thread(ctypes.Structure):
            _fields_ = [('size', wintypes.DWORD), ('usage', wintypes.DWORD),
                ('identifier', wintypes.DWORD), ('owner', wintypes.DWORD),
                ('priority', wintypes.LONG), ('delta', wintypes.LONG), ('flags', wintypes.DWORD)]
        for name in ('Thread32First', 'Thread32Next'):
            function = getattr(self.api, name)
            function.argtypes = [wintypes.HANDLE, ctypes.POINTER(Thread)]
            function.restype = wintypes.BOOL
        snapshot = self.api.CreateToolhelp32Snapshot(4, 0)
        if snapshot == ctypes.c_void_p(-1).value:
            raise ctypes.WinError(ctypes.get_last_error())
        try:
            thread = Thread()
            thread.size = ctypes.sizeof(thread)
            found = self.api.Thread32First(snapshot, ctypes.byref(thread))
            resumed = False
            while found:
                if thread.owner == process.pid:
                    handle = self.api.OpenThread(2, False, thread.identifier)
                    if not handle:
                        raise ctypes.WinError(ctypes.get_last_error())
                    try:
                        count = self.api.ResumeThread(handle)
                        if count == 0xFFFFFFFF:
                            raise ctypes.WinError(ctypes.get_last_error())
                        resumed = resumed or count > 0
                    finally:
                        self.api.CloseHandle(handle)
                found = self.api.Thread32Next(snapshot, ctypes.byref(thread))
            if not resumed:
                raise RuntimeError('Suspended native check has no primary thread')
        finally:
            self.api.CloseHandle(snapshot)

    def member_pids(self):
        # Accounting.ActiveProcesses can include terminated processes with retained
        # references. A complete, bounded PID inventory is needed to test liveness.
        class ProcessIds(ctypes.Structure):
            _fields_ = [('assigned', ctypes.c_uint32), ('listed', ctypes.c_uint32),
                        ('pids', ctypes.c_size_t * 4096)]
        members = ProcessIds()
        if not self.api.QueryInformationJobObject(
                self.handle, 3, ctypes.byref(members), ctypes.sizeof(members), None):
            raise ctypes.WinError(ctypes.get_last_error())
        if members.assigned != members.listed or members.listed > len(members.pids):
            raise OSError('Incomplete or oversized Windows job process inventory')
        pids = list(members.pids[:members.listed])
        if len(set(pids)) != len(pids) or any(not 0 < pid <= 0xffffffff for pid in pids):
            raise OSError('Invalid Windows job process inventory')
        return set(pids)

    def has_live_children(self, root_pid):
        terminal = {root_pid}  # The caller already observed this process's exit.
        handles = []
        try:
            for _ in range(4):
                remaining = self.member_pids() - terminal
                if not remaining:
                    return False
                for pid in remaining:
                    handle = self.api.OpenProcess(0x00100000, False, pid)  # SYNCHRONIZE
                    if not handle:
                        raise ctypes.WinError(ctypes.get_last_error())
                    # Retain terminal-member references while caching their PIDs,
                    # so a new descendant cannot reuse an already-classified ID.
                    handles.append(handle)
                    state = self.api.WaitForSingleObject(handle, 0)
                    if state == 258:  # WAIT_TIMEOUT: still running.
                        return True
                    if state == 0xffffffff:  # WAIT_FAILED
                        raise ctypes.WinError(ctypes.get_last_error())
                    if state != 0:  # WAIT_OBJECT_0: exited, regardless of exit code.
                        raise OSError('Unexpected Windows process wait result')
                    terminal.add(pid)
                # A terminal member might have spawned a descendant before exiting.
                # Recheck without sleeping; continuous changes fail within this bound.
            raise OSError('Windows job process inventory changed while checking completion')
        finally:
            for handle in reversed(handles):
                self.api.CloseHandle(handle)

    def close(self):
        if self.handle:
            self.api.CloseHandle(self.handle)
            self.handle = None


class ProcessGroup:
    def __init__(self):
        self.job = WindowsJob() if os.name == 'nt' else None
        self.options = {'creationflags': subprocess.CREATE_NEW_PROCESS_GROUP | 4} if self.job else {'start_new_session': True}

    def attach(self, process):
        if self.job:
            self.job.attach(process)

    def close(self, process):
        orphaned = False
        try:
            if self.job:
                orphaned = process.poll() is not None and self.job.has_live_children(process.pid)
            else:
                try:
                    os.killpg(process.pid, 0)
                    orphaned = process.poll() is not None
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
        finally:
            if self.job:
                self.job.close()
            if process.poll() is None:
                process.kill()
            process.wait(timeout=30)
        return orphaned
