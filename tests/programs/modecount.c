/* modecount.exe: a console program for tests/rosetta.sh (patch 0010). Prints the primary
 * display's mode count from EnumDisplaySettings as MODES=<n>, then the distinct resolutions as
 * RESOLUTIONS=<n>. */
#include <windows.h>
#include <stdio.h>

int main(void)
{
    static DWORD seen[4096][2];
    DEVMODEW dm;
    DWORD i, j, modes = 0, resolutions = 0;

    for (i = 0;; i++)
    {
        memset(&dm, 0, sizeof(dm));
        dm.dmSize = sizeof(dm);
        if (!EnumDisplaySettingsW(NULL, i, &dm)) break;
        modes++;
        for (j = 0; j < resolutions; j++)
            if (seen[j][0] == dm.dmPelsWidth && seen[j][1] == dm.dmPelsHeight) break;
        if (j == resolutions && resolutions < 4096)
        {
            seen[resolutions][0] = dm.dmPelsWidth;
            seen[resolutions][1] = dm.dmPelsHeight;
            resolutions++;
        }
    }
    printf("MODES=%lu\nRESOLUTIONS=%lu\n", modes, resolutions);
    return 0;
}
