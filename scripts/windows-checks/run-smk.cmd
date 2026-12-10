@echo off
rem Runs smk.exe under Wine with what Windows gives a program and Wine does not: a TEMP
rem directory and Git for Windows' bash on the PATH. Wine crashes when TMPDIR is set from Linux,
rem so smk gets its directory from TEMP, set here. The exit code goes to exit-code.txt for scripts/windows-checks.sh;
rem the redirection comes first, as cmd would read a code of 1 or 2 before `>` as a handle.
set TEMP=Z:\work\temp
set PATH=Z:\git\usr\bin;%PATH%
Z:\work\smk.exe %*
> Z:\work\exit-code.txt echo %ERRORLEVEL%
