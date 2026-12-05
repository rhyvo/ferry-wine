/* vkcheck.exe: a 64-bit console program for tests/smoke.sh. Creates a Vulkan instance through
 * Wine's vulkan-1.dll and prints the number of physical devices and the first one's name:
 *   VULKAN_DEVICES=1
 *   VULKAN_DEVICE=Apple M1
 * No Vulkan headers needed: only the few types it uses are declared here.
 * Build: x86_64-w64-mingw32-gcc -O2 -o vkcheck.exe tests/programs/vkcheck.c */
#include <windows.h>
#include <stdio.h>
#include <stdint.h>

typedef struct
{
    int sType;   /* VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO = 1 */
    const void *pNext;
    uint32_t flags;
    const void *pApplicationInfo;
    uint32_t enabledLayerCount;
    const char *const *ppEnabledLayerNames;
    uint32_t enabledExtensionCount;
    const char *const *ppEnabledExtensionNames;
} instance_create_info;

typedef int (WINAPI *create_instance_fn)( const instance_create_info *, const void *, void ** );
typedef int (WINAPI *enum_devices_fn)( void *, uint32_t *, void ** );
typedef void (WINAPI *get_properties_fn)( void *, unsigned char * );

int main(void)
{
    HMODULE vulkan = LoadLibraryA( "vulkan-1.dll" );
    instance_create_info info = { 1 };
    void *instance = NULL, *devices[16];
    unsigned char props[1024];   /* VkPhysicalDeviceProperties; deviceName at offset 20 */
    uint32_t count = 16;
    create_instance_fn create_instance;
    enum_devices_fn enum_devices;
    get_properties_fn get_properties;
    int res;

    if (!vulkan) { printf( "VULKAN_ERROR=no vulkan-1.dll (%lu)\n", GetLastError() ); return 1; }
    create_instance = (create_instance_fn)GetProcAddress( vulkan, "vkCreateInstance" );
    enum_devices = (enum_devices_fn)GetProcAddress( vulkan, "vkEnumeratePhysicalDevices" );
    get_properties = (get_properties_fn)GetProcAddress( vulkan, "vkGetPhysicalDeviceProperties" );
    if (!create_instance || !enum_devices || !get_properties) { printf( "VULKAN_ERROR=missing exports\n" ); return 1; }
    if ((res = create_instance( &info, NULL, &instance ))) { printf( "VULKAN_ERROR=vkCreateInstance %d\n", res ); return 1; }
    if ((res = enum_devices( instance, &count, devices )) < 0) { printf( "VULKAN_ERROR=vkEnumeratePhysicalDevices %d\n", res ); return 1; }
    printf( "VULKAN_DEVICES=%u\n", count );
    if (count)
    {
        get_properties( devices[0], props );
        printf( "VULKAN_DEVICE=%.256s\n", (const char *)props + 20 );
    }
    return 0;
}
