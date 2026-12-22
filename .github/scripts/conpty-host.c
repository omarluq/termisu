#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

static const char *markers[] = {"READY", "INPUT", "RESIZED"};
static HANDLE frames[3];

// Drain even during ClosePseudoConsole. A frame can span multiple pipe reads.
static DWORD WINAPI drain(void *output) {
    char buffer[4096];
    size_t matched = 0, stage = 0;
    DWORD count;
    while (ReadFile(output, buffer, sizeof(buffer), &count, NULL)) {
        fwrite(buffer, 1, count, stderr);
        for (DWORD i = 0; i < count && stage < 3; ++i) {
            const char *marker = markers[stage];
            matched = buffer[i] == marker[matched] ? matched + 1 : (buffer[i] == marker[0]);
            if (!marker[matched]) {
                if (!SetEvent(frames[stage++])) return 1;
                matched = 0;
            }
        }
    }
    return GetLastError() == ERROR_BROKEN_PIPE ? 0 : 1;
}

#define CHECK(call) do { if (!(call)) { \
    fprintf(stderr, "\nFailed: %s (last error %lu)\n", #call, GetLastError()); \
    goto cleanup; \
} } while (0)

int main(void) {
    HANDLE input = NULL, output = NULL, reader = NULL, in_read = NULL, out_write = NULL;
    HPCON console = NULL;
    STARTUPINFOEXW startup = {0};
    PROCESS_INFORMATION child = {0};
    SIZE_T bytes = 0;
    DWORD written, code;
    int result = 1;
    BOOL initialized = FALSE;
    wchar_t command[] = L"bin\\conpty-probe.exe";
    startup.StartupInfo.cb = sizeof(startup);
    CHECK(CreatePipe(&in_read, &input, NULL, 0));
    CHECK(CreatePipe(&output, &out_write, NULL, 0));
    CHECK(CreatePseudoConsole((COORD){80, 24}, in_read, out_write, 0, &console) == S_OK);
    CloseHandle(in_read);
    CloseHandle(out_write);
    in_read = out_write = NULL;
    for (int i = 0; i < 3; ++i) {
        frames[i] = CreateEventW(NULL, TRUE, FALSE, NULL);
        CHECK(frames[i]);
    }
    reader = CreateThread(NULL, 0, drain, output, 0, NULL);
    CHECK(reader);
    InitializeProcThreadAttributeList(NULL, 1, 0, &bytes);
    startup.lpAttributeList = malloc(bytes);
    CHECK(startup.lpAttributeList);
    CHECK(InitializeProcThreadAttributeList(startup.lpAttributeList, 1, 0, &bytes));
    initialized = TRUE;
    CHECK(UpdateProcThreadAttribute(startup.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE,
                                    console, sizeof(console), NULL, NULL));
    CHECK(CreateProcessW(NULL, command, NULL, NULL, FALSE, EXTENDED_STARTUPINFO_PRESENT,
                         NULL, NULL, &startup.StartupInfo, &child));
    CloseHandle(child.hThread);
    for (int i = 0; i < 3; ++i) {
        HANDLE waits[] = {frames[i], child.hProcess};
        fprintf(stdout, "Waiting for %s\n", markers[i]);
        fflush(stdout);
        CHECK(WaitForMultipleObjects(2, waits, FALSE, 10000) == WAIT_OBJECT_0);
        if (i == 1) {
            CHECK(ResizePseudoConsole(console, (COORD){100, 30}) == S_OK);
        } else {
            CHECK(WriteFile(input, i == 0 ? "k" : "q", 1, &written, NULL) && written == 1);
        }
    }
    CHECK(WaitForSingleObject(child.hProcess, 5000) == WAIT_OBJECT_0);
    CHECK(GetExitCodeProcess(child.hProcess, &code) && code == 0);
    result = 0;

cleanup:
    if (initialized) DeleteProcThreadAttributeList(startup.lpAttributeList);
    free(startup.lpAttributeList);
    if (in_read) CloseHandle(in_read);
    if (out_write) CloseHandle(out_write);
    if (child.hProcess) {
        if (result) TerminateProcess(child.hProcess, 1);
        CloseHandle(child.hProcess);
    }
    if (console) ClosePseudoConsole(console);
    if (reader) {
        if (WaitForSingleObject(reader, 5000) != WAIT_OBJECT_0 ||
            !GetExitCodeThread(reader, &code) || code != 0) return 1;
        CloseHandle(reader);
    }
    for (int i = 0; i < 3; ++i) if (frames[i]) CloseHandle(frames[i]);
    if (input) CloseHandle(input);
    if (output) CloseHandle(output);
    return result;
}
