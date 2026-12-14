// The CEF helper executable (GPU, renderer, plugin, alerts and utility processes).
// One binary, copied into every "<App> Helper*.app" bundle by build_cef_app.sh.
#include "include/cef_app.h"
#include "include/wrapper/cef_library_loader.h"

int main(int argc, char* argv[]) {
  CefScopedLibraryLoader library_loader;
  if (!library_loader.LoadInHelper()) return 1;
  CefMainArgs main_args(argc, argv);
  return CefExecuteProcess(main_args, nullptr, nullptr);
}
