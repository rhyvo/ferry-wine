/* glmap.exe: a 32-bit program for tests/cw-fixes.sh (patch 0009). It makes an OpenGL context on a
 * hidden window, fills a 1 MB buffer with a pattern, maps it (glMapBuffer, read-write), checks the
 * pattern through the mapping, writes a new one, unmaps it and reads the buffer back with
 * glGetBufferSubData. Prints GLMAP=ok, GLMAP=fail <why>, or GLMAP=skip <why> without OpenGL.
 * Build: i686-w64-mingw32-gcc -O2 -o glmap.exe tests/programs/glmap.c -lopengl32 -lgdi32 */
#include <windows.h>
#include <GL/gl.h>
#include <stdio.h>
#include <stdlib.h>

#define GL_ARRAY_BUFFER 0x8892
#define GL_STATIC_DRAW 0x88E4
#define GL_READ_WRITE 0x88BA
typedef ptrdiff_t GLsizeiptr_;
typedef void (APIENTRY *PGENBUFFERS)(GLsizei, GLuint *);
typedef void (APIENTRY *PBINDBUFFER)(GLenum, GLuint);
typedef void (APIENTRY *PBUFFERDATA)(GLenum, GLsizeiptr_, const void *, GLenum);
typedef void *(APIENTRY *PMAPBUFFER)(GLenum, GLenum);
typedef GLboolean (APIENTRY *PUNMAPBUFFER)(GLenum);
typedef void (APIENTRY *PGETBUFFERSUBDATA)(GLenum, ptrdiff_t, GLsizeiptr_, void *);

#define SIZE (1024 * 1024)

int main(void)
{
    PIXELFORMATDESCRIPTOR pfd = { sizeof(pfd), 1, PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER,
                                  PFD_TYPE_RGBA, 32 };
    PGENBUFFERS pglGenBuffers; PBINDBUFFER pglBindBuffer; PBUFFERDATA pglBufferData;
    PMAPBUFFER pglMapBuffer; PUNMAPBUFFER pglUnmapBuffer; PGETBUFFERSUBDATA pglGetBufferSubData;
    unsigned int *data = malloc(SIZE), *back = malloc(SIZE), *map;
    HWND hwnd;
    HDC hdc;
    HGLRC ctx;
    GLuint buf;
    int i, fmt;

    setvbuf(stdout, NULL, _IONBF, 0);
    hwnd = CreateWindowA("static", "glmap", WS_POPUP, 0, 0, 64, 64, NULL, NULL, NULL, NULL);
    hdc = GetDC(hwnd);
    if (!(fmt = ChoosePixelFormat(hdc, &pfd)) || !SetPixelFormat(hdc, fmt, &pfd) ||
        !(ctx = wglCreateContext(hdc)) || !wglMakeCurrent(hdc, ctx))
    {
        printf("GLMAP=skip no OpenGL context (%lu)\n", GetLastError());
        return 0;
    }
    printf("GL_VERSION=%s\n", (const char *)glGetString(GL_VERSION));
    pglGenBuffers = (void *)wglGetProcAddress("glGenBuffers");
    pglBindBuffer = (void *)wglGetProcAddress("glBindBuffer");
    pglBufferData = (void *)wglGetProcAddress("glBufferData");
    pglMapBuffer = (void *)wglGetProcAddress("glMapBuffer");
    pglUnmapBuffer = (void *)wglGetProcAddress("glUnmapBuffer");
    pglGetBufferSubData = (void *)wglGetProcAddress("glGetBufferSubData");
    if (!pglGenBuffers || !pglBindBuffer || !pglBufferData || !pglMapBuffer || !pglUnmapBuffer || !pglGetBufferSubData)
    {
        printf("GLMAP=skip no buffer object functions\n");
        return 0;
    }

    for (i = 0; i < SIZE / 4; i++) data[i] = 0x10000000 + i;
    pglGenBuffers(1, &buf);
    pglBindBuffer(GL_ARRAY_BUFFER, buf);
    pglBufferData(GL_ARRAY_BUFFER, SIZE, data, GL_STATIC_DRAW);
    if (!(map = pglMapBuffer(GL_ARRAY_BUFFER, GL_READ_WRITE)))
    {
        printf("GLMAP=fail glMapBuffer returned NULL (error %#x)\n", glGetError());
        return 0;
    }
    printf("MAP_ADDRESS=%p\n", map);
    for (i = 0; i < SIZE / 4; i++)
        if (map[i] != 0x10000000 + i) { printf("GLMAP=fail read %#x at %d through the map\n", map[i], i); return 0; }
    for (i = 0; i < SIZE / 4; i++) map[i] = 0x20000000 + i;
    if (!pglUnmapBuffer(GL_ARRAY_BUFFER)) { printf("GLMAP=fail glUnmapBuffer failed\n"); return 0; }
    pglGetBufferSubData(GL_ARRAY_BUFFER, 0, SIZE, back);
    for (i = 0; i < SIZE / 4; i++)
        if (back[i] != 0x20000000 + i) { printf("GLMAP=fail read back %#x at %d after unmap\n", back[i], i); return 0; }
    printf("GLMAP=ok\n");
    wglMakeCurrent(NULL, NULL);
    wglDeleteContext(ctx);
    return 0;
}
