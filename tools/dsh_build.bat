@echo off
set JAVA_HOME=D:\develop\AndroidStudio\jbr
cd /d D:\kaifa\gt_listen
del /q D:\kaifa\gt_listen\tools\dsh_build.log 2>nul
call D:\develop\flutter\bin\flutter.bat build apk --release > D:\kaifa\gt_listen\tools\dsh_build.log 2>&1
echo BUILD_EXIT=%ERRORLEVEL% >> D:\kaifa\gt_listen\tools\dsh_build.log
