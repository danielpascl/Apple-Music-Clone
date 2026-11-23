@echo off
REM Builds a release APK without needing anything on your PATH.
REM Run from anywhere: double-click this file.

set ANDROID_HOME=C:\dev\tooling\android-sdk
set ANDROID_SDK_ROOT=%ANDROID_HOME%
set JAVA_HOME=C:\dev\tooling\jdk\jdk-17.0.21+9

cd /d "%~dp0"

echo.
echo === flutter analyze ===
call "C:\dev\tools\flutter\bin\flutter.bat" analyze lib test
if errorlevel 1 goto :failed

echo.
echo === flutter test ===
call "C:\dev\tools\flutter\bin\flutter.bat" test
if errorlevel 1 goto :failed

echo.
echo === building release APK ===
call "C:\dev\tools\flutter\bin\flutter.bat" build apk --release
if errorlevel 1 goto :failed

echo.
echo ============================================================
echo  APK ready:
echo  %~dp0build\app\outputs\flutter-apk\app-release.apk
echo ============================================================
pause
exit /b 0

:failed
echo.
echo BUILD FAILED - scroll up for the error.
pause
exit /b 1
