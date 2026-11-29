/* External, x64-only crash diagnostics for the Windows Standalone GUI.
 * No code runs in the faulting process and no third-party debugger is needed. */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <dbghelp.h>
#include <psapi.h>
#include <stdint.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>

#if !defined(_WIN64) || !defined(__x86_64__)
#error The AOWIS Windows support launcher requires x86-64.
#endif

static void report_error(const char *operation)
{
    fprintf(stderr, "%s failed (Windows error %lu)\n", operation,
            (unsigned long)GetLastError());
}

static void print_wide(const wchar_t *value)
{
    char utf8[4096];
    if (WideCharToMultiByte(CP_UTF8, 0, value, -1, utf8, sizeof(utf8), NULL, NULL))
        fputs(utf8, stdout);
    else
        fputs("<unavailable>", stdout);
}

static void print_address(HANDLE process, DWORD64 address)
{
    MEMORY_BASIC_INFORMATION memory;
    wchar_t path[1024];
    printf("0x%016" PRIx64, (uint64_t)address);
    if (VirtualQueryEx(process, (LPCVOID)(uintptr_t)address, &memory, sizeof(memory))
        && memory.Type == MEM_IMAGE && memory.AllocationBase) {
        DWORD64 base = (DWORD64)(uintptr_t)memory.AllocationBase;
        DWORD length = GetModuleFileNameExW(process, (HMODULE)memory.AllocationBase,
                                           path, sizeof(path) / sizeof(path[0]));
        if (length && length < sizeof(path) / sizeof(path[0])) {
            const wchar_t *name = wcsrchr(path, L'\\');
            fputs("  ", stdout);
            print_wide(name ? name + 1 : path);
        } else {
            fputs("  <image>", stdout);
        }
        printf("+0x%" PRIx64, (uint64_t)(address - base));
    }
}

static void report_crash(HANDLE process, const DEBUG_EVENT *event)
{
    const EXCEPTION_RECORD *record = &event->u.Exception.ExceptionRecord;
    printf("\n=== AOWIS UNHANDLED WINDOWS EXCEPTION ===\n"
           "PID: %lu  Thread: %lu  Exception: 0x%08lx\nFault address: ",
           (unsigned long)event->dwProcessId, (unsigned long)event->dwThreadId,
           (unsigned long)record->ExceptionCode);
    print_address(process, (DWORD64)(uintptr_t)record->ExceptionAddress);
    putchar('\n');
    if ((record->ExceptionCode == EXCEPTION_ACCESS_VIOLATION ||
         record->ExceptionCode == EXCEPTION_IN_PAGE_ERROR) && record->NumberParameters >= 2) {
        ULONG_PTR kind = record->ExceptionInformation[0];
        printf("Access: %s at 0x%016" PRIx64 "\n",
               kind == 0 ? "read" : kind == 1 ? "write" : kind == 8 ? "execute" : "unknown",
               (uint64_t)record->ExceptionInformation[1]);
    }

    HANDLE thread = OpenThread(THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION,
                               FALSE, event->dwThreadId);
    if (!thread) {
        report_error("OpenThread");
        return;
    }
    CONTEXT context = {0};
    context.ContextFlags = CONTEXT_FULL;
    if (!GetThreadContext(thread, &context)) {
        report_error("GetThreadContext");
        CloseHandle(thread);
        return;
    }
    printf("RIP=0x%016" PRIx64 " RSP=0x%016" PRIx64 " RBP=0x%016" PRIx64 "\n",
           (uint64_t)context.Rip, (uint64_t)context.Rsp, (uint64_t)context.Rbp);
    /* Use the local distribution only, not a configured remote symbol server.
     * The developer resolves MinGW DWARF using the retained matching EXE. */
    SymSetOptions(SYMOPT_DEFERRED_LOADS | SYMOPT_FAIL_CRITICAL_ERRORS | SYMOPT_NO_PROMPTS);
    BOOL symbols = SymInitialize(process, ".", TRUE);
    if (!symbols)
        report_error("SymInitialize");

    STACKFRAME64 frame = {0};
    frame.AddrPC.Offset = context.Rip;
    frame.AddrPC.Mode = AddrModeFlat;
    frame.AddrStack.Offset = context.Rsp;
    frame.AddrStack.Mode = AddrModeFlat;
    frame.AddrFrame.Offset = context.Rbp;
    frame.AddrFrame.Mode = AddrModeFlat;
    DWORD64 previous_pc = 0, previous_sp = 0;
    unsigned int count = 0;
    puts("Faulting thread stack (module-relative addresses):");
    while (frame.AddrPC.Offset && count < 64) {
        if (count && frame.AddrPC.Offset == previous_pc && frame.AddrStack.Offset == previous_sp)
            break;
        printf("#%02u ", count++);
        print_address(process, frame.AddrPC.Offset);
        putchar('\n');
        previous_pc = frame.AddrPC.Offset;
        previous_sp = frame.AddrStack.Offset;
        if (!symbols || !StackWalk64(IMAGE_FILE_MACHINE_AMD64, process, thread, &frame,
                                      &context, NULL, SymFunctionTableAccess64,
                                      SymGetModuleBase64, NULL))
            break;
    }
    if (count <= 1)
        puts("Stack unwinding incomplete; the exception and first address are still useful.");
    if (symbols)
        SymCleanup(process);
    CloseHandle(thread);
    puts("=== END AOWIS EXCEPTION REPORT ===\n");
}

static void forward_debug_string(HANDLE process, const OUTPUT_DEBUG_STRING_INFO *info)
{
    /* WaitForDebugEvent normally receives ANSI strings. Handle Unicode too. */
    SIZE_T units = info->nDebugStringLength;
    if (!units)
        return;
    SIZE_T width = info->fUnicode ? sizeof(wchar_t) : 1;
    SIZE_T bytes = units * width, received = 0;
    void *buffer = calloc(units + 1, width);
    if (!buffer)
        return;
    if (ReadProcessMemory(process, info->lpDebugStringData, buffer, bytes, &received)) {
        fputs("[debug] ", stdout);
        if (info->fUnicode)
            print_wide((const wchar_t *)buffer);
        else
            fputs((const char *)buffer, stdout);
        putchar('\n');
    }
    free(buffer);
}

static BOOL inherit_standard_handle(DWORD id, HANDLE *target)
{
    HANDLE original = GetStdHandle(id);
    if (!original || original == INVALID_HANDLE_VALUE) {
        SetLastError(ERROR_INVALID_HANDLE);
        return FALSE;
    }
    return DuplicateHandle(GetCurrentProcess(), original, GetCurrentProcess(),
                           target, 0, TRUE, DUPLICATE_SAME_ACCESS);
}

int main(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    setvbuf(stderr, NULL, _IONBF, 0);
    wchar_t directory[32768], exe[32768], command[32768];
    DWORD length = GetModuleFileNameW(NULL, directory, 32768);
    if (!length || length >= 32768) {
        report_error("GetModuleFileNameW");
        return 1;
    }
    wchar_t *separator = wcsrchr(directory, L'\\');
    if (!separator)
        return 1;
    *separator = L'\0';
    if (swprintf(exe, 32768, L"%ls\\aowis-server-gui.exe", directory) < 0 ||
        swprintf(command, 32768, L"\"%ls\"", exe) < 0)
        return 1;
    if (!SetCurrentDirectoryW(directory) || !SetEnvironmentVariableW(L"QT_FORCE_STDERR_LOGGING", L"1")) {
        report_error("Set up diagnostics environment");
        return 1;
    }
    STARTUPINFOW startup = {0};
    PROCESS_INFORMATION child = {0};
    startup.cb = sizeof(startup);
    startup.dwFlags = STARTF_USESTDHANDLES;
    BOOL handles_ok = inherit_standard_handle(STD_INPUT_HANDLE, &startup.hStdInput)
        && inherit_standard_handle(STD_OUTPUT_HANDLE, &startup.hStdOutput)
        && inherit_standard_handle(STD_ERROR_HANDLE, &startup.hStdError);
    if (!handles_ok)
        report_error("Inherit console handles");
    BOOL launched = handles_ok && CreateProcessW(exe, command, NULL, NULL, TRUE,
                                                 DEBUG_ONLY_THIS_PROCESS, NULL, directory,
                                                 &startup, &child);
    if (handles_ok && !launched)
        report_error("CreateProcessW");
    if (startup.hStdInput) CloseHandle(startup.hStdInput);
    if (startup.hStdOutput) CloseHandle(startup.hStdOutput);
    if (startup.hStdError) CloseHandle(startup.hStdError);
    if (!launched)
        return 1;

    printf("AOWIS support session, PID %lu\n", (unsigned long)child.dwProcessId);
    puts("Use AOWIS normally. Copy the entire terminal output if a problem occurs.\n");
    BOOL initial_breakpoint = TRUE, finished = FALSE;
    DWORD exit_code = 1;
    while (!finished) {
        DEBUG_EVENT event;
        if (!WaitForDebugEvent(&event, INFINITE)) {
            report_error("WaitForDebugEvent");
            break;
        }
        DWORD status = DBG_CONTINUE;
        switch (event.dwDebugEventCode) {
        case CREATE_PROCESS_DEBUG_EVENT:
            if (event.u.CreateProcessInfo.hFile) CloseHandle(event.u.CreateProcessInfo.hFile);
            break;
        case LOAD_DLL_DEBUG_EVENT:
            if (event.u.LoadDll.hFile) CloseHandle(event.u.LoadDll.hFile);
            break;
        case OUTPUT_DEBUG_STRING_EVENT:
            forward_debug_string(child.hProcess, &event.u.DebugString);
            break;
        case EXCEPTION_DEBUG_EVENT:
            if (initial_breakpoint && event.u.Exception.dwFirstChance &&
                event.u.Exception.ExceptionRecord.ExceptionCode == EXCEPTION_BREAKPOINT) {
                initial_breakpoint = FALSE;
            } else {
                /* Do not mistake handled SEH/C++ exceptions for crashes. */
                status = DBG_EXCEPTION_NOT_HANDLED;
                if (!event.u.Exception.dwFirstChance)
                    report_crash(child.hProcess, &event);
            }
            break;
        case EXIT_PROCESS_DEBUG_EVENT:
            exit_code = event.u.ExitProcess.dwExitCode;
            finished = TRUE;
            break;
        default:
            break;
        }
        if (!ContinueDebugEvent(event.dwProcessId, event.dwThreadId, status)) {
            report_error("ContinueDebugEvent");
            exit_code = 1;
            break;
        }
    }
    CloseHandle(child.hThread);
    CloseHandle(child.hProcess);
    printf("\nAOWIS session exit code: 0x%08lx\n", (unsigned long)exit_code);
    return (int)exit_code;
}
