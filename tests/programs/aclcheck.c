/* aclcheck.exe: a 64-bit console program for tests/cw-fixes.sh (patch 0015). The test runs it as
 * EpicGamesLauncher.exe, for which advapi32 rewrites the owner and ACL that GetNamedSecurityInfoW
 * returns. It queries a file's security owner-only (no DACL pointer, which crashed), then owner and
 * DACL, and prints ACL_OWNER_ONLY=ok, OWNER=<sid>, ACL_ENTRIES=<n> and ACL_DONE. */
#include <windows.h>
#include <aclapi.h>
#include <sddl.h>
#include <stdio.h>

int main(void)
{
    WCHAR path[MAX_PATH];
    PSECURITY_DESCRIPTOR sd = NULL;
    PSID owner = NULL;
    PACL dacl = NULL;
    LPWSTR str;
    DWORD err;

    setvbuf(stdout, NULL, _IONBF, 0);
    GetModuleFileNameW(NULL, path, MAX_PATH);

    err = GetNamedSecurityInfoW(path, SE_FILE_OBJECT, OWNER_SECURITY_INFORMATION, &owner, NULL, NULL, NULL, &sd);
    printf("ACL_OWNER_ONLY=%s\n", err ? "error" : "ok");
    if (!err && ConvertSidToStringSidW(owner, &str)) { printf("OWNER=%ls\n", str); LocalFree(str); }
    LocalFree(sd);

    sd = NULL;
    err = GetNamedSecurityInfoW(path, SE_FILE_OBJECT, OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
                                &owner, NULL, &dacl, NULL, &sd);
    printf("ACL_ENTRIES=%d\n", err || !dacl ? -1 : (int)dacl->AceCount);
    LocalFree(sd);
    printf("ACL_DONE\n");
    return 0;
}
