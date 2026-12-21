cmake_minimum_required(VERSION 3.21)
project(notch VERSION 0.18.1 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# D-Bus integrations (battery / Bluetooth, music player, KDE Connect, colour picker) are Linux's. Windows has
# none of that, and NOTCH_NO_DBUS builds the same stubs on Linux so those paths can be run and tested here.
option(NOTCH_NO_DBUS "Build without the D-Bus integrations (what Windows gets)" OFF)
if(UNIX AND NOT APPLE AND NOT NOTCH_NO_DBUS)
    set(NOTCH_DBUS ON)
endif()
find_package(Qt6 6.5 REQUIRED COMPONENTS Core Gui Widgets Sql Concurrent Network Quick Test)
if(NOTCH_DBUS)
    find_package(Qt6 6.5 REQUIRED COMPONENTS DBus)
endif()
find_package(LayerShellQt QUIET)
find_package(KF6WindowSystem QUIET) # blur behind the dock on KDE Plasma
find_package(KF6IdleTime QUIET)     # the stretch reminder's idle time on Wayland
qt_standard_project_setup(REQUIRES 6.5)
qt_policy(SET QTP0004 NEW)

if(MSVC)
    add_compile_options(/W3 /utf-8) # sources hold UTF-8 text (通知, tests with accents)
    add_compile_definitions(NOMINMAX WIN32_LEAN_AND_MEAN _CRT_SECURE_NO_WARNINGS)
else()
    add_compile_options(-Wall -Wextra)
endif()

# UI-free core: storage, file operations, cleanup. Shared by the app and tests.
qt_add_library(notch_core STATIC
    src/models/FileItem.h
    src/repositories/FileRepository.h src/repositories/FileRepository.cpp
    src/services/FileService.h src/services/FileService.cpp
    src/services/CleanupService.h src/services/CleanupService.cpp
    src/services/FolderWatcher.h src/services/FolderWatcher.cpp
    src/services/TextTools.h
    src/services/GpuInfo.h src/services/GpuInfo.cpp src/services/Chunker.h src/services/TaskSuggest.h src/services/Retrieval.h src/services/KnowledgeStore.h src/services/KnowledgeStore.cpp src/audio/HardwarePlan.h src/services/Watermark.h src/services/PdfSecurity.h src/services/Stamp.h src/services/Matting.h src/services/DocTools.h src/services/DocTools.cpp src/services/ConvertModel.h src/services/Languages.h src/services/OcrPacks.h src/services/OcrPacks.cpp src/services/PdfText.h src/services/DocSummaryModel.h src/services/DocSummarize.h src/services/DocSummarize.cpp
    src/services/PdfEngine.h src/services/PdfEngine.cpp
    src/services/Vault.h src/services/Vault.cpp
    src/services/ShareCrypto.h src/services/ShareCrypto.cpp
    src/services/Signature.h src/services/Signature.cpp src/services/FormModel.h src/services/FormStore.h src/services/FormStore.cpp src/services/FormServer.h src/services/FormServer.cpp src/services/DeviceLabel.h
    src/services/QrImage.h src/services/QrImage.cpp
    src/services/ShareServer.h src/services/ShareServer.cpp
    src/services/Invite.h src/services/Invite.cpp
    src/services/ZipWriter.h src/services/ZipWriter.cpp
    src/services/NearbyCrypto.h src/services/NearbyCrypto.cpp
    src/services/NearbyService.h src/services/NearbyService.cpp
    src/platform/Lyrics.h src/platform/Lyrics.cpp src/platform/LrcParser.h
    src/audio/ModelUse.h src/audio/ModelUse.cpp src/audio/AudioStore.h src/audio/AudioStore.cpp src/audio/AudioPipeline.h src/audio/AudioPipeline.cpp src/audio/ModelCatalog.h src/audio/ModelStore.h src/audio/InstallQueue.h src/audio/InstallQueue.cpp src/audio/ModelBundles.h src/audio/ModelStore.cpp src/audio/AudioJson.h src/audio/Summarize.h src/audio/Punct.h src/audio/SherpaRun.h src/audio/TranscriptExport.h src/audio/Aligner.h src/audio/SummaryModel.h src/audio/Vad.h src/audio/WavFile.h src/audio/LiveSegmenter.h src/audio/LivePrompt.h
    third_party/qrcodegen.cpp
)
set_source_files_properties(third_party/qrcodegen.cpp PROPERTIES COMPILE_OPTIONS "-w") # vendored (MIT)
# AES-GCM comes from OpenSSL's libcrypto; ShareCrypto declares the few calls it uses itself, so building needs
# no OpenSSL headers on Linux (Qt Network already loads libcrypto). Windows links the OpenSSL import library.
if(WIN32)
    find_package(OpenSSL REQUIRED)
    set(NOTCH_CRYPTO OpenSSL::Crypto)
else()
    find_library(NOTCH_CRYPTO NAMES crypto libcrypto.so.3 REQUIRED)
endif()
qt_add_resources(notch_core share PREFIX "/share" BASE server FILES server/page.html server/form.html) # one page for the relay and local shares
qt_add_resources(notch_core migrations PREFIX "/" BASE database FILES
    database/migrations/001_initial.sql
    database/migrations/002_categories.sql
    database/migrations/003_keep.sql
    database/migrations/004_recently_removed.sql
    database/migrations/005_vault.sql
    database/migrations/006_category_empty.sql
)
target_include_directories(notch_core PUBLIC src third_party)
target_link_libraries(notch_core PUBLIC Qt6::Core Qt6::Gui Qt6::Sql Qt6::Network Qt6::Concurrent ${NOTCH_CRYPTO})
# The PDF tools inside the program, so nothing has to be installed for them (Windows has no poppler or ghostscript): Qt PDF (pdfium) reads
# pages and text, the qpdf library (Apache 2.0) merges, splits, picks pages and locks or unlocks. Either missing: those tools use the
# external programs as before (src/services/PdfEngine.h). Windows: the qtpdf module of Qt, and `vcpkg install qpdf:x64-windows`.
option(NOTCH_PDF_ENGINE "Do the PDF tools inside the program (Qt PDF + qpdf) when they are found" ON)
if(NOTCH_PDF_ENGINE)
    find_package(Qt6 QUIET COMPONENTS Pdf)
    if(TARGET Qt6::Pdf)
        target_link_libraries(notch_core PUBLIC Qt6::Pdf)
        target_compile_definitions(notch_core PUBLIC NOTCH_HAVE_QTPDF)
    else()
        message(WARNING "Qt PDF not found: PDF pages and text need poppler-utils installed")
    endif()
    find_package(qpdf CONFIG QUIET)
    if(TARGET qpdf::libqpdf)
        target_link_libraries(notch_core PUBLIC qpdf::libqpdf)
        target_compile_definitions(notch_core PUBLIC NOTCH_HAVE_QPDF)
    else()
        message(WARNING "qpdf not found: merging, splitting and locking PDFs need poppler-utils and ghostscript installed")
    endif()
endif()
if(WIN32)
    target_link_libraries(notch_core PUBLIC dxgi) # which graphics processors there are (GpuInfo)
endif() # Gui: QImage/QPdfWriter in DocTools

qt_add_executable(notch
    src/main.cpp
    src/app/NotchController.h src/app/NotchController.cpp src/app/FileFilter.h src/app/FileFilter.cpp
    src/app/ShareController.h src/app/ShareController.cpp src/app/CloudController.h src/app/CloudController.cpp src/models/CloudModel.h
    src/app/ShareSession.h src/app/ShareSession.cpp
    src/app/NearbyController.h src/app/NearbyController.cpp
    src/services/CoverCache.h src/services/CoverCache.cpp
    src/models/FileItemModel.h src/models/FileItemModel.cpp
    src/platform/DesktopIntegration.h src/platform/DesktopIntegration.cpp
    src/platform/SystemEvents.h
    src/platform/MediaPlayers.h
    src/platform/AudioLevels.h src/platform/AudioLevels.cpp
    src/platform/KdeConnect.h
    src/platform/Theme.h src/platform/Theme.cpp
    src/platform/ColorPicker.h
    src/platform/AndroidAdb.h src/platform/AndroidMirror.h src/platform/AndroidMirror.cpp
    src/platform/AppDock.h src/platform/AppDock.cpp src/platform/DockModel.h
    src/platform/Activities.h src/platform/Activities.cpp
    src/app/DocSummaryController.h src/app/DocSummaryController.cpp src/app/VisionController.h src/app/VisionController.cpp src/app/MattingController.h src/app/MattingController.cpp src/app/RecordController.h src/app/RecordController.cpp src/app/FormController.h src/app/FormController.cpp src/app/FormRelay.h src/app/FormRelay.cpp src/services/OnnxRuntime.h src/services/OnnxRuntime.cpp src/app/KnowledgeController.h src/app/KnowledgeController.cpp src/app/TaskSuggestController.h src/app/TaskSuggestController.cpp src/app/TranslateController.h src/app/TranslateController.cpp src/app/AssistantChat.h src/app/AssistantChat.cpp src/app/LanguageController.h src/app/LanguageController.cpp src/audio/LiveSession.h src/audio/LiveSession.cpp src/audio/Hardware.h src/audio/Hardware.cpp src/audio/AudioController.h src/audio/AudioController.cpp src/audio/SherpaTagger.cpp src/audio/SherpaCleaner.cpp src/audio/AudioModels.h src/audio/MeetingRecorder.h src/audio/MeetingRecorder.cpp src/audio/AudioPlayback.cpp src/audio/RecorderMath.h
    src/audio/AudioEngines.h src/audio/AudioEngines.cpp src/audio/EngineParse.h src/audio/SystemMemory.h
    src/platform/Assistant.h src/platform/Assistant.cpp src/platform/MicCapture.h src/platform/MicCapture.cpp
    src/platform/AssistantModel.h src/platform/AssistantCorpus.h src/platform/UtteranceModel.h src/platform/WhisperEngine.h src/platform/WhisperEngine.cpp
    src/platform/Wellbeing.h src/platform/Wellbeing.cpp src/platform/WellbeingModel.h
    src/platform/Sounds.h src/platform/Sounds.cpp src/platform/SoundsModel.h
    src/platform/Karaoke.h src/platform/Karaoke.cpp src/platform/KaraokeModel.h
    src/platform/GamingMode.h src/platform/GamingMode.cpp src/platform/GamingModel.h
    src/platform/PanelBar.h src/platform/PanelBar.cpp
    src/platform/QuickSettings.h src/platform/QuickSettings.cpp src/platform/SystemStats.h src/platform/SystemStats.cpp src/platform/ClipboardHistory.h src/platform/ClipboardHistory.cpp src/platform/MemoryTuner.h src/platform/MemoryTuner.cpp src/platform/Monitors.h src/platform/Monitors.cpp src/platform/MonitorModel.h src/platform/ChildLife.h src/platform/PhotoBooth.h src/platform/PhotoBooth.cpp src/platform/PhotoModel.h src/platform/PanelModel.h
    src/platform/AppMenu.h src/platform/AppMenu.cpp src/platform/DbusMenuModel.h src/platform/CalendarModel.h src/platform/Prayer.h src/platform/Prayer.cpp src/platform/PrayerModel.h src/platform/Cities.h src/platform/Tasks.h src/platform/Tasks.cpp src/platform/TasksModel.h src/platform/Updates.h src/platform/Updates.cpp src/platform/UpdateModel.h src/platform/Doomscroll.h src/platform/Doomscroll.cpp src/platform/DoomscrollModel.h src/platform/Launcher.h src/platform/Launcher.cpp src/platform/LauncherModel.h src/platform/ColorFormat.h src/platform/TrayHost.h src/platform/TrayHost.cpp src/platform/ApiTester.h src/platform/ApiTester.cpp src/platform/ApiTesterModel.h
    src/platform/SshManager.h src/platform/SshManager.cpp src/platform/SshModel.h
    src/platform/DatabaseManager.h src/platform/DatabaseManager.cpp src/platform/DbModel.h
    src/platform/CodingAgent.h src/platform/CodingAgent.cpp src/platform/CodingAgentModel.h src/platform/AgentStore.h src/platform/AgentStore.cpp src/platform/AgentTools.h
    src/platform/SecureFiles.h src/platform/SecretsStore.h src/platform/NotchPaths.h src/platform/ProcessRunner.h src/platform/ScriptSandbox.h src/platform/AppLaunch.h src/services/GuiImageProvider.h
    src/platform/DesktopNotifications.h src/platform/DesktopNotifications.cpp src/platform/NotificationFilter.h
)
if(NOTCH_DBUS)
    target_sources(notch PRIVATE src/platform/SystemEvents.cpp src/platform/MediaPlayers.cpp
                                 src/platform/KdeConnect.cpp src/platform/ColorPicker.cpp)
else()
    target_sources(notch PRIVATE src/platform/SystemEvents_other.cpp) # the rest are header-only stubs
endif()
if(WIN32)
    # KDE Connect for Windows runs a D-Bus of its own; QtDBus loads its libdbus at runtime (KdeConnect.cpp).
    find_package(Qt6 6.5 REQUIRED COMPONENTS DBus)
    target_sources(notch PRIVATE src/platform/KdeConnect.cpp)
    target_link_libraries(notch PRIVATE Qt6::DBus)
    target_compile_definitions(notch PRIVATE NOTCH_HAVE_KDECONNECT)
    target_sources(notch PRIVATE src/platform/WinPrivacy.h src/platform/WinPrivacy.cpp src/platform/ColorPicker_win.cpp
                                 src/platform/WinAudioSessions.h src/platform/WinAudioSessions.cpp
                                 src/platform/WinVolume.h src/platform/WinVolume.cpp src/platform/MicCapture_win.cpp
                                 src/platform/WinBluetooth.h src/platform/WinBluetooth.cpp
                                 src/platform/WinAppBar.h src/platform/WinAppBar.cpp
                                 src/platform/MediaPlayers_win.cpp src/platform/MediaNames.h src/platform/AudioLevels_win.cpp
                                 src/platform/DesktopNotifications_win.cpp src/platform/SearchHotkey_win.h src/platform/SearchHotkey_win.cpp)
    # user32/shell32: AppDock lists and raises windows, asks the Recycle Bin, enumerates shell:AppsFolder.
    # ole32/advapi32: microphone, registry, COM (UWP ActivateApplication). uuid: CLSID_ApplicationActivationManager.
    # windowsapp: the WinRT APIs (Bluetooth, media sessions) through C++/WinRT, which ships with the Windows SDK.
    target_link_libraries(notch PRIVATE user32 shell32 ole32 advapi32 crypt32 windowsapp winmm uuid) # winmm: PlaySound; crypt32: the saved Discord sign-in is encrypted for this user (on Linux it is a file only you can read)
    # C++/WinRT's coroutine support needs C++20 (under C++17 it pulls in the removed <experimental/coroutine>).
    set_source_files_properties(src/platform/WinBluetooth.cpp src/platform/MediaPlayers_win.cpp
                                src/platform/DesktopNotifications_win.cpp
                                PROPERTIES COMPILE_OPTIONS "/std:c++20")
    configure_file(packaging/windows/notch.rc.in ${CMAKE_CURRENT_BINARY_DIR}/notch.rc)
    target_sources(notch PRIVATE ${CMAKE_CURRENT_BINARY_DIR}/notch.rc)
    set_target_properties(notch PROPERTIES WIN32_EXECUTABLE TRUE) # a window, not a console
endif()
target_sources(notch PRIVATE src/platform/DiscordRpc.h src/platform/DiscordRpc.cpp) # Windows and Linux; other systems build it but never start it
# The Discord app behind "muted / deafened" in the island. Pass them on the command line or from CI secrets
# (-DNOTCH_DISCORD_CLIENT_ID=... -DNOTCH_DISCORD_CLIENT_SECRET=...); never write them in a file that is committed.
# Without them the feature says so in Settings and the island still shows in-call / talking.
set(NOTCH_DISCORD_CLIENT_ID "" CACHE STRING "Discord application client ID")
set(NOTCH_DISCORD_CLIENT_SECRET "" CACHE STRING "Discord application client secret")
# Or from a `.env` next to this file (copy .env.example); a value given with -D wins.
if(EXISTS "${CMAKE_SOURCE_DIR}/.env")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/.env")
    file(STRINGS "${CMAKE_SOURCE_DIR}/.env" _notch_env REGEX "^NOTCH_DISCORD_CLIENT_(ID|SECRET)=")
    foreach(_line IN LISTS _notch_env)
        string(REGEX MATCH "^([A-Z_]+)=(.*)$" _unused "${_line}")
        set(_name "${CMAKE_MATCH_1}")
        set(_value "${CMAKE_MATCH_2}")
        string(STRIP "${_value}" _value)
        string(REGEX REPLACE "^\"(.*)\"$" "\\1" _value "${_value}") # allow quotes
        if(NOT ${_name})
            set(${_name} "${_value}")
        endif()
    endforeach()
endif()
# The values go into a generated header, not onto the compiler's command line: MSVC/Ninja strip the quotes of a
# -DNAME="value" define, and a secret that starts with a digit then fails to compile.
set(_discord_id "")
set(_discord_secret "")
if(NOTCH_DISCORD_CLIENT_ID AND NOTCH_DISCORD_CLIENT_SECRET)
    string(REPLACE "\\" "\\\\" _discord_id "${NOTCH_DISCORD_CLIENT_ID}")
    string(REPLACE "\"" "\\\"" _discord_id "${_discord_id}")
    string(REPLACE "\\" "\\\\" _discord_secret "${NOTCH_DISCORD_CLIENT_SECRET}")
    string(REPLACE "\"" "\\\"" _discord_secret "${_discord_secret}")
endif()
file(WRITE "${CMAKE_BINARY_DIR}/generated/notch_discord_app.h"
     "#pragma once\n#define NOTCH_DISCORD_CLIENT_ID \"${_discord_id}\"\n#define NOTCH_DISCORD_CLIENT_SECRET \"${_discord_secret}\"\n")
# The key that signs the releases' checksum files (public: 64 hex characters of an Ed25519 key, made by scripts/gen-update-key.sh and
# committed as packaging/update-pubkey.hex). Without the file the program cannot check an update itself and says so.
set(_update_key "")
if(EXISTS "${CMAKE_SOURCE_DIR}/packaging/update-pubkey.hex")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/packaging/update-pubkey.hex")
    file(READ "${CMAKE_SOURCE_DIR}/packaging/update-pubkey.hex" _update_key)
    string(STRIP "${_update_key}" _update_key)
    if(NOT _update_key MATCHES "^[0-9a-fA-F]{64}$")
        message(WARNING "packaging/update-pubkey.hex is not 64 hex characters: updates cannot be checked by this build")
        set(_update_key "")
    endif()
endif()
file(WRITE "${CMAKE_BINARY_DIR}/generated/notch_update_key.h" "#pragma once\n#define NOTCH_UPDATE_PUBKEY_HEX \"${_update_key}\"\n")
target_include_directories(notch PRIVATE "${CMAKE_BINARY_DIR}/generated")
qt_add_qml_module(notch
    URI Notch
    VERSION 1.0
    QML_FILES
        src/qml/Main.qml src/qml/FileItemDelegate.qml src/qml/CloudTile.qml src/qml/Tray.qml src/qml/MediaCard.qml src/qml/Equalizer.qml
        src/qml/AgentTab.qml src/qml/AgentSidebar.qml src/qml/AgentTodoCard.qml src/qml/AgentPlanCard.qml src/qml/AgentProviderEditor.qml src/qml/AgentChoice.qml src/qml/AgentCopyText.qml src/qml/AgentStep.qml src/qml/AgentBadge.qml src/qml/AgentSuggest.qml src/qml/AgentActivity.qml src/qml/FolderPicker.qml
        # shared controls
        src/qml/PillButton.qml src/qml/IconButton.qml src/qml/Toggle.qml src/qml/PulseDot.qml
        src/qml/SectionLabel.qml src/qml/Caption.qml src/qml/DarkMenu.qml src/qml/DarkMenuItem.qml src/qml/Mascot.qml src/qml/DarkSeparator.qml
        src/qml/SettingToggle.qml src/qml/Chip.qml src/qml/WheelScroller.qml
        src/qml/NotePage.qml src/qml/CameraTuning.qml src/qml/SettingsPage.qml src/qml/LineIcon.qml src/qml/SharePopup.qml src/qml/LimitRow.qml src/qml/DateRangePicker.qml src/qml/FormCard.qml src/qml/FormField.qml src/qml/FormKind.qml src/qml/FormsList.qml src/qml/FormEditor.qml src/qml/FormShare.qml src/qml/FormAnswers.qml src/qml/IncomingPopup.qml src/qml/ActionBar.qml src/qml/Bar.qml src/qml/Segmented.qml src/qml/GlassLayer.qml src/qml/Launcher.qml src/qml/SignalIcon.qml src/qml/CircleAction.qml src/qml/ColorPage.qml src/qml/AppMenuPopup.qml src/qml/CalendarCard.qml src/qml/QuickSettings.qml src/qml/ClipboardPage.qml src/qml/DocsPage.qml src/qml/LanguagePicker.qml src/qml/HardwareCard.qml src/qml/KnowledgeCard.qml src/qml/AiModelsCard.qml src/qml/AskPanel.qml src/qml/PdfTools.qml src/qml/FormsTab.qml src/qml/ValueSlider.qml src/qml/SmartChips.qml src/qml/AudioPage.qml src/qml/AudioPlayer.qml src/qml/AudioPlayerLinux.qml src/qml/AudioList.qml src/qml/AudioLive.qml src/qml/AudioDetail.qml src/qml/AudioTranscript.qml src/qml/AudioNotes.qml src/qml/AudioActions.qml src/qml/AudioFollowUp.qml src/qml/AssistantPage.qml src/qml/AudioTranslate.qml src/qml/AudioTidy.qml src/qml/PhoneSetup.qml src/qml/PhoneWindow.qml src/qml/AudioPlayerBar.qml src/qml/AudioJobStrip.qml src/qml/LiveBar.qml src/qml/StageText.qml src/qml/AudioSection.qml src/qml/AudioTimeLink.qml src/qml/AudioBullets.qml src/qml/AudioTopic.qml src/qml/AudioTabs.qml src/qml/AudioAvatar.qml src/qml/SearchPanel.qml src/qml/CameraPage.qml src/qml/CameraView.qml src/qml/RecordView.qml src/qml/LyricsPanel.qml
        src/qml/Dock.qml src/qml/TimerPage.qml src/qml/TasksPage.qml src/qml/ArtColor.qml src/qml/MarqueeText.qml src/qml/CoverArt.qml src/qml/DiscordBadge.qml src/qml/DevPage.qml src/qml/ApiPage.qml src/qml/ApiEnvEditor.qml src/qml/ApiRunPanel.qml src/qml/SshTab.qml src/qml/DbTab.qml src/qml/Field.qml src/qml/ConfirmDialog.qml src/qml/EmptyState.qml src/qml/Card.qml src/qml/SelectableRow.qml
    RESOURCES
        src/qml/icons/back.svg src/qml/icons/close.svg src/qml/icons/plus.svg src/qml/icons/lock.svg
        src/qml/images/traktir.jpeg src/qml/icons/info.svg src/qml/icons/grid.svg src/qml/icons/ethernet.svg src/qml/icons/eye.svg src/qml/icons/eye-off.svg src/qml/icons/external.svg src/qml/icons/undo.svg src/qml/icons/play.svg src/qml/icons/pause.svg src/qml/icons/stop.svg src/qml/icons/minus.svg src/qml/icons/check.svg src/qml/icons/copy.svg src/qml/icons/pin.svg src/qml/icons/image.svg src/qml/icons/eyedropper.svg src/qml/icons/unlock.svg src/qml/icons/trash.svg src/qml/icons/palette.svg src/qml/icons/pen.svg
        src/qml/icons/cloud.svg src/qml/icons/gear.svg src/qml/icons/sort.svg src/qml/icons/camera.svg src/qml/icons/download.svg src/qml/icons/upload.svg
        src/qml/icons/phone.svg src/qml/icons/search.svg src/qml/icons/share.svg src/qml/icons/wifi.svg src/qml/icons/server.svg src/qml/icons/notch.png src/qml/icons/laptop.svg src/qml/icons/folder.svg src/qml/icons/music.svg src/qml/icons/gamepad.svg src/qml/icons/dock.svg src/qml/icons/heart.svg src/qml/icons/panel.svg src/qml/icons/volume.svg src/qml/icons/volume-off.svg src/qml/icons/sun.svg src/qml/icons/chevron.svg src/qml/icons/bluetooth.svg src/qml/icons/headphones.svg
        src/qml/icons/timer.svg src/qml/icons/doc.svg src/qml/icons/globe.svg src/qml/icons/mic.svg src/qml/icons/ai.svg src/qml/icons/lyrics.svg src/qml/icons/mic-off.svg src/qml/icons/notifications.svg
        # made by tools/make_sounds.py
        src/qml/sounds/break-over.wav src/qml/sounds/device.wav src/qml/sounds/drop.wav src/qml/sounds/notify.wav src/qml/sounds/pick.wav
        src/qml/sounds/plug-in.wav src/qml/sounds/plug-out.wav src/qml/sounds/receive.wav src/qml/sounds/ring.wav src/qml/sounds/send.wav
        src/qml/sounds/stretch.wav src/qml/sounds/timer.wav src/qml/sounds/trash.wav src/qml/sounds/warning.wav
)
# Widgets: QApplication backs the tray icon (Qt.labs.platform falls back to QSystemTrayIcon).
target_link_libraries(notch PRIVATE notch_core Qt6::Gui Qt6::Widgets Qt6::Quick Qt6::Concurrent Qt6::Network)
target_compile_definitions(notch PRIVATE NOTCH_VERSION="${PROJECT_VERSION}")
if(NOTCH_DBUS)
    target_link_libraries(notch PRIVATE Qt6::DBus)
    target_compile_definitions(notch PRIVATE NOTCH_HAVE_DBUS)
    # libdbus itself: watching other apps' notifications needs a monitor connection, which QtDBus can't be.
    find_package(PkgConfig QUIET)
    if(PkgConfig_FOUND)
        pkg_check_modules(DBUS1 QUIET IMPORTED_TARGET dbus-1)
    endif()
    if(DBUS1_FOUND)
        target_link_libraries(notch PRIVATE PkgConfig::DBUS1)
        target_compile_definitions(notch PRIVATE NOTCH_HAVE_LIBDBUS)
    else()
        message(STATUS "libdbus-1 development files not found: notifications from other apps won't show in the notch")
    endif()
endif()
if(KF6IdleTime_FOUND)
    target_link_libraries(notch PRIVATE KF6::IdleTime)
    target_compile_definitions(notch PRIVATE NOTCH_HAVE_KIDLETIME)
    message(STATUS "KF6IdleTime found: the stretch reminder reads the idle time from it")
endif()
if(KF6WindowSystem_FOUND)
    target_link_libraries(notch PRIVATE KF6::WindowSystem)
    target_compile_definitions(notch PRIVATE NOTCH_HAVE_KWINDOWSYSTEM)
    message(STATUS "KF6WindowSystem found: the dock can blur what's behind it")
endif()
if(LayerShellQt_FOUND)
    target_link_libraries(notch PRIVATE LayerShellQt::Interface)
    target_compile_definitions(notch PRIVATE NOTCH_HAVE_LAYERSHELL)
    # Window::setScreen is newer than the layer-shell-qt of some distributions (Debian 13 has none);
    # without it the surface goes to the window's own screen, which is what Notch asks for anyway.
    include(CheckCXXSourceCompiles)
    set(CMAKE_REQUIRED_LIBRARIES LayerShellQt::Interface)
    check_cxx_source_compiles("#include <LayerShellQt/window.h>
        int main() { LayerShellQt::Window *w = nullptr; w->setScreen(nullptr); }" NOTCH_LAYERSHELL_SET_SCREEN)
    unset(CMAKE_REQUIRED_LIBRARIES)
    if(NOTCH_LAYERSHELL_SET_SCREEN)
        target_compile_definitions(notch PRIVATE NOTCH_LAYERSHELL_SET_SCREEN)
    endif()
    message(STATUS "LayerShellQt found: Wayland layer-shell placement enabled")
else()
    message(WARNING "LayerShellQt not found: on Wayland the pill cannot be pinned to the top edge")
endif()

# Offline voice assistant: whisper.cpp (MIT) turns speech into text on this computer; the model is downloaded on request
# from Settings. Built from source at a pinned tag, CPU only, for any x86-64 with AVX2 (2013 and newer). Without network
# or git the assistant is simply left out (the program says so in Settings).
option(NOTCH_VOICE "Offline voice assistant (whisper.cpp)" ON)
if(NOTCH_VOICE)
    include(FetchContent)
    find_package(Git QUIET)
    set(_whisper_ok OFF)
    if(DEFINED FETCHCONTENT_SOURCE_DIR_WHISPER)
        set(_whisper_ok ON)
    elseif(GIT_FOUND)
        execute_process(COMMAND ${GIT_EXECUTABLE} ls-remote --exit-code https://github.com/ggml-org/whisper.cpp.git v1.9.5
                        RESULT_VARIABLE _whisper_reach OUTPUT_QUIET ERROR_QUIET TIMEOUT 20)
        if(_whisper_reach EQUAL 0)
            set(_whisper_ok ON)
        endif()
    endif()
    if(_whisper_ok)
        # Static, in the program itself: on Windows whisper.cpp otherwise builds whisper.dll, ggml*.dll and parakeet.dll, and a
        # copy of notch.exe without them dies at start (STATUS_DLL_NOT_FOUND).
        set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
        set(GGML_BACKEND_DL OFF CACHE BOOL "" FORCE)
        set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
        set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
        set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
        set(WHISPER_SDL2 OFF CACHE BOOL "" FORCE)
        set(GGML_BUILD_TESTS OFF CACHE BOOL "" FORCE)
        set(GGML_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
        # The graphics card (Vulkan: NVIDIA, AMD and Intel with one build) for the speech model, when the Vulkan headers and the shader
        # compiler (glslc) are here. Without them the build is the processor-only one it always was.
        option(NOTCH_GPU "Use a graphics processor for the speech model (Vulkan), when it can be built" ON)
        set(NOTCH_GPU_BUILT OFF)
        if(NOTCH_GPU)
            find_package(Vulkan QUIET COMPONENTS glslc)
            find_package(SPIRV-Headers QUIET) # ggml-vulkan needs these too (Linux: spirv-headers)
            if(Vulkan_FOUND AND Vulkan_GLSLC_EXECUTABLE AND SPIRV-Headers_FOUND)
                set(GGML_VULKAN ON CACHE BOOL "" FORCE)
                set(NOTCH_GPU_BUILT ON)
            else()
                set(GGML_VULKAN OFF CACHE BOOL "" FORCE)
                message(STATUS "GPU support for the speech model is left out: the Vulkan headers, glslc or the SPIRV headers were not found (Linux: libvulkan-dev glslc spirv-headers)")
            endif()
        endif()
        set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
        set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
        set(GGML_CCACHE OFF CACHE BOOL "" FORCE)
        if(CMAKE_SYSTEM_PROCESSOR MATCHES "x86_64|AMD64|amd64")
            set(GGML_AVX ON CACHE BOOL "" FORCE)
            set(GGML_AVX2 ON CACHE BOOL "" FORCE)
            set(GGML_FMA ON CACHE BOOL "" FORCE)
            set(GGML_F16C ON CACHE BOOL "" FORCE)
        endif()
        # whisper.cpp is linked into notch statically; its own install rules (headers, .a files, cmake and pkg-config files) must
        # not end up in the .deb or the installer (EXCLUDE_FROM_ALL for FetchContent needs CMake 3.28; older ones ship the extras).
        if(CMAKE_VERSION VERSION_GREATER_EQUAL 3.28)
            FetchContent_Declare(whisper GIT_REPOSITORY https://github.com/ggml-org/whisper.cpp.git GIT_TAG v1.9.5 GIT_SHALLOW ON EXCLUDE_FROM_ALL)
        else()
            FetchContent_Declare(whisper GIT_REPOSITORY https://github.com/ggml-org/whisper.cpp.git GIT_TAG v1.9.5 GIT_SHALLOW ON)
        endif()
        FetchContent_MakeAvailable(whisper)
        # The recognizer is all arithmetic: unoptimised (a Debug build) it takes half a minute for one command, so it is always built
        # with optimisation (MSVC Debug cannot mix it with its run-time checks; the Windows CI builds Release).
        if(NOT MSVC)
            foreach(_t ggml ggml-base ggml-cpu whisper)
                if(TARGET ${_t})
                    target_compile_options(${_t} PRIVATE $<$<CONFIG:Debug>:-O2>)
                endif()
            endforeach()
        endif()
        target_link_libraries(notch PRIVATE whisper)
        target_compile_definitions(notch PRIVATE NOTCH_HAVE_WHISPER)
        if(NOTCH_GPU_BUILT)
            target_compile_definitions(notch PRIVATE NOTCH_GPU_BUILT)
            message(STATUS "whisper.cpp: the speech model can run on a graphics processor (Vulkan)")
        endif()
        message(STATUS "whisper.cpp: the offline voice assistant is built in")
    else()
        message(STATUS "whisper.cpp could not be fetched (no git or no network): building without the voice assistant")
    endif()
endif()

include(GNUInstallDirs)
install(TARGETS notch RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
if(UNIX AND NOT APPLE)
    install(FILES packaging/notch.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
endif()

enable_testing()
qt_add_executable(tst_core tests/tst_core.cpp)
target_compile_definitions(tst_core PRIVATE NOTCH_SOURCE_DIR="${CMAKE_SOURCE_DIR}")
target_link_libraries(tst_core PRIVATE notch_core Qt6::Test)
target_sources(tst_core PRIVATE src/services/OnnxRuntime.cpp src/audio/SherpaTagger.cpp src/app/FormRelay.cpp)
if(MSVC) # tst_core.cpp holds every pure test and has grown past the 65 535 sections MSVC allows in one object file
    target_compile_options(tst_core PRIVATE /bigobj)
endif()
add_test(NAME tst_core COMMAND tst_core)

# The shelf controller with many files: needs the controller itself, not just the core library. Not on Windows: the controller
# needs that platform's own sources (WinPrivacy and more), which only the app links.
if(NOT WIN32)
    qt_add_executable(tst_shelf tests/tst_shelf.cpp src/app/NotchController.h src/app/NotchController.cpp src/app/FileFilter.h src/app/FileFilter.cpp
                      src/models/FileItemModel.h src/models/FileItemModel.cpp)
    target_include_directories(tst_shelf PRIVATE src)
    target_link_libraries(tst_shelf PRIVATE notch_core Qt6::Test Qt6::Gui Qt6::Quick Qt6::Network Qt6::Concurrent)
    add_test(NAME tst_shelf COMMAND tst_shelf)
endif()
# The cloud shelf against a real relay (server/relay.py with a fake S3, started by the test; skipped when python3 is missing).
if(NOT WIN32)
    qt_add_executable(tst_cloud tests/tst_cloud.cpp src/app/NotchController.h src/app/NotchController.cpp src/app/FileFilter.h src/app/FileFilter.cpp
                      src/models/FileItemModel.h src/models/FileItemModel.cpp src/app/ShareController.h src/app/ShareController.cpp
                      src/app/ShareSession.h src/app/ShareSession.cpp src/app/CloudController.h src/app/CloudController.cpp src/models/CloudModel.h
                      src/app/FormController.h src/app/FormController.cpp src/app/FormRelay.h src/app/FormRelay.cpp)
    target_include_directories(tst_cloud PRIVATE src)
    target_compile_definitions(tst_cloud PRIVATE NOTCH_SOURCE_DIR="${CMAKE_SOURCE_DIR}")
    target_link_libraries(tst_cloud PRIVATE notch_core Qt6::Test Qt6::Gui Qt6::Quick Qt6::Network Qt6::Concurrent)
    add_test(NAME tst_cloud COMMAND tst_cloud)
endif()
qt_add_executable(tst_codingagent tests/tst_codingagent.cpp src/platform/CodingAgent.h src/platform/CodingAgent.cpp src/platform/AgentStore.h src/platform/AgentStore.cpp src/platform/AgentTools.h)
target_include_directories(tst_codingagent PRIVATE src)
target_link_libraries(tst_codingagent PRIVATE Qt6::Core Qt6::Gui Qt6::Network Qt6::Test)
add_test(NAME tst_codingagent COMMAND tst_codingagent)
# The layout of every page and every Settings section, checked in a throwaway profile on Qt's offscreen platform (see `notch --ui-check`).
# Not on Windows: its config and data folders are not the XDG ones this test points elsewhere.
if(NOT WIN32)
    set(NOTCH_UI_CHECK_HOME "${CMAKE_BINARY_DIR}/ui-check-home")
    add_test(NAME ui_check_clean COMMAND ${CMAKE_COMMAND} -E remove_directory "${NOTCH_UI_CHECK_HOME}")
    add_test(NAME ui_check COMMAND notch --ui-check)
    set_tests_properties(ui_check_clean PROPERTIES FIXTURES_SETUP ui_check_home)
    set_tests_properties(ui_check PROPERTIES FIXTURES_REQUIRED ui_check_home TIMEOUT 240
        ENVIRONMENT "QT_QPA_PLATFORM=offscreen;XDG_CONFIG_HOME=${NOTCH_UI_CHECK_HOME}/config;XDG_DATA_HOME=${NOTCH_UI_CHECK_HOME}/data")
endif()

if(UNIX AND NOT APPLE)
set(CPACK_GENERATOR DEB)
set(CPACK_PACKAGE_NAME notch)
set(CPACK_PACKAGE_CONTACT "kevien.oj@gmail.com")
set(CPACK_PACKAGE_DESCRIPTION_SUMMARY "Temporary file shelf for KDE Plasma")
set(CPACK_DEBIAN_PACKAGE_SHLIBDEPS ON)
set(CPACK_DEBIAN_PACKAGE_DEPENDS "libqt6sql6-sqlite, layer-shell-qt, qml6-module-qtquick, qml6-module-qtquick-controls, qml6-module-qtquick-layouts, qml6-module-qtquick-window, qml6-module-qtqml-workerscript, qml6-module-qtquick-templates, qml6-module-qtquick-shapes, qml6-module-qtquick-effects, qml6-module-qtquick-dialogs, qml6-module-qt-labs-platform, qml6-module-qtcore, pulseaudio-utils, poppler-utils, ghostscript, unzip, gocryptfs, fuse3, qt6-svg-plugins, qt6-image-formats-plugins, fonts-noto-cjk")
if(NOTCH_GPU_BUILT)
    string(APPEND CPACK_DEBIAN_PACKAGE_DEPENDS ", libvulkan1") # the program is linked to the Vulkan loader
endif()
set(CPACK_DEBIAN_PACKAGE_RECOMMENDS "tesseract-ocr, tesseract-ocr-ind, qml6-module-qtmultimedia, ffmpeg, libreoffice-core | libreoffice, p7zip-full") # the Camera page (loaded only when it is opened); ffmpeg: audio and video conversion; LibreOffice: Office documents; p7zip: extracting .7z / .rar
set(CPACK_DEBIAN_FILE_NAME DEB-DEFAULT)
include(CPack)
endif()
