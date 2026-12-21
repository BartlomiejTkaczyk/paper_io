#include "include/paper_io/paper_io_plugin_c_api.h"

#include <flutter/plugin_registrar_windows.h>

#include "paper_io_plugin.h"

void PaperIoPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  paper_io::PaperIoPlugin::RegisterWithRegistrar(
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}
