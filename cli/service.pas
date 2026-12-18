{ SPDX-License-Identifier: MIT
  Copyright (c) 2026 Ingo Jache }

unit service;

{ abdecker - "abdecker service": "abdecker serve" as a Windows service, without
  a wrapper such as NSSM (IJ, 2026-12-18).

  - install: creates the service "abdecker" (start with Windows, restart after
    a crash), its command line "abdecker.exe service run" with the options of
    serve, and starts it. Again: the new options, the service restarts.
  - It runs as Local Service: network only, no rights on the computer.
  - Only from a folder users cannot write to (Program Files): whoever could
    replace the exe would run code as the service. --force skips the check,
    but never for the user folders (C:\Users): Local Service cannot read there,
    Windows refuses the start with "access denied" (IJ's test, 2026-12-18).
  - A service that does not start stays installed, so that one can look into
    it (log, event viewer) and change it (IJ, 2026-12-18).
  - The log goes to %ProgramData%\abdecker\serve.log (a service has no
    console), at most LogMaxSize, then serve.log.1. install creates the folder
    with write access for Local Service.
  - run: called by the service manager only. The server runs in a thread of
    its own; on stop ServiceMain reports "stopped" and ends the process
    (requests still running are cut off).

  Windows only; elsewhere the command says how to use systemd. The API is
  declared here, the same for Delphi and Free Pascal. }

{$IFDEF FPC}
  {$MODE DELPHI}
  {$H+}
  {$PACKRECORDS C}
{$ENDIF}

interface

uses
  commands;

function RunService(const o: TCliOptions): Integer;

implementation

uses
{$IFDEF FPC}
  SysUtils, Classes, SyncObjs,
{$ELSE}
  System.SysUtils, System.Classes, System.SyncObjs,
{$ENDIF}
  clihelp, cliutils, http, serve;

const
  Subcommands: array[0..5] of string = ('install', 'uninstall', 'start', 'stop', 'status', 'run');

{$IFDEF MSWINDOWS}

type
  DWORD = Cardinal;
  BOOL = LongBool;
  TWinHandle = NativeUInt;
  PWChar = PWideChar;

  TServiceStatus = record
    dwServiceType, dwCurrentState, dwControlsAccepted, dwWin32ExitCode,
    dwServiceSpecificExitCode, dwCheckPoint, dwWaitHint: DWORD;
  end;

  TServiceTableEntry = record
    lpServiceName: PWChar;
    lpServiceProc: Pointer;
  end;

  TServiceDescription = record
    lpDescription: PWChar;
  end;

  TScAction = record
    ActionType, Delay: DWORD;
  end;

  TServiceFailureActions = record
    dwResetPeriod: DWORD;
    lpRebootMsg, lpCommand: PWChar;
    cActions: DWORD;
    lpsaActions: Pointer;
  end;

  TQueryServiceConfig = record
    dwServiceType, dwStartType, dwErrorControl: DWORD;
    lpBinaryPathName, lpLoadOrderGroup: PWChar;
    dwTagId: DWORD;
    lpDependencies, lpServiceStartName, lpDisplayName: PWChar;
  end;
  PQueryServiceConfig = ^TQueryServiceConfig;

  TSecurityAttributes = record
    nLength: DWORD;
    lpSecurityDescriptor: Pointer;
    bInheritHandle: BOOL;
  end;

const
  advapi = 'advapi32.dll';
  kernel = 'kernel32.dll';

  SC_MANAGER_CONNECT = $0001;
  SC_MANAGER_CREATE_SERVICE = $0002;
  SERVICE_QUERY_CONFIG = $0001;
  SERVICE_CHANGE_CONFIG = $0002;
  SERVICE_QUERY_STATUS = $0004;
  SERVICE_START = $0010;
  SERVICE_STOP = $0020;
  ACCESS_DELETE = $00010000;

  SERVICE_WIN32_OWN_PROCESS = $10;
  SERVICE_AUTO_START = 2;
  SERVICE_ERROR_NORMAL = 1;
  SERVICE_STOPPED = 1;
  SERVICE_START_PENDING = 2;
  SERVICE_STOP_PENDING = 3;
  SERVICE_RUNNING = 4;
  SERVICE_ACCEPT_STOP = 1;
  SERVICE_ACCEPT_SHUTDOWN = 4;
  SERVICE_CONTROL_STOP = 1;
  SERVICE_CONTROL_SHUTDOWN = 5;
  SERVICE_CONTROL_INTERROGATE = 4;
  SERVICE_CONFIG_DESCRIPTION = 1;
  SERVICE_CONFIG_FAILURE_ACTIONS = 2;
  SC_ACTION_NONE = 0;
  SC_ACTION_RESTART = 1;

  NO_ERROR = 0;
  ERROR_ACCESS_DENIED = 5;
  ERROR_CALL_NOT_IMPLEMENTED = 120;
  ERROR_ALREADY_EXISTS = 183;
  ERROR_SERVICE_ALREADY_RUNNING = 1056;
  ERROR_SERVICE_DOES_NOT_EXIST = 1060;
  ERROR_SERVICE_NOT_ACTIVE = 1062;
  ERROR_FAILED_SERVICE_CONTROLLER_CONNECT = 1063;
  ERROR_SERVICE_SPECIFIC_ERROR = 1066;

  FILE_APPEND_DATA = $0004;
  FILE_SHARE_READ = 1;
  FILE_SHARE_WRITE = 2;
  FILE_SHARE_DELETE = 4;
  OPEN_ALWAYS = 4;
  FILE_ATTRIBUTE_NORMAL = $80;
  INVALID_HANDLE = High(NativeUInt);
  MOVEFILE_REPLACE_EXISTING = 1;
  DACL_SECURITY_INFORMATION = 4;
  Forever = DWORD($FFFFFFFF);

  ServiceName = 'abdecker';
  DisplayName = 'abdecker serve';
  ServiceAccount = 'NT AUTHORITY\LocalService';
  LogMaxSize = 10 * 1024 * 1024;
  { the log folder: full access for the system and administrators, change for
    Local Service, read for users; not inherited from %ProgramData% }
  LogFolderSddl = 'D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1301bf;;;LS)(A;OICI;FR;;;BU)';

function OpenSCManagerW(lpMachineName, lpDatabaseName: PWChar; dwDesiredAccess: DWORD): TWinHandle;
  stdcall; external advapi;
function OpenServiceW(hSCManager: TWinHandle; lpServiceName: PWChar; dwDesiredAccess: DWORD): TWinHandle;
  stdcall; external advapi;
function CreateServiceW(hSCManager: TWinHandle; lpServiceName, lpDisplayName: PWChar;
  dwDesiredAccess, dwServiceType, dwStartType, dwErrorControl: DWORD; lpBinaryPathName,
  lpLoadOrderGroup: PWChar; lpdwTagId: Pointer; lpDependencies, lpServiceStartName,
  lpPassword: PWChar): TWinHandle; stdcall; external advapi;
function ChangeServiceConfigW(hService: TWinHandle; dwServiceType, dwStartType, dwErrorControl: DWORD;
  lpBinaryPathName, lpLoadOrderGroup: PWChar; lpdwTagId: Pointer; lpDependencies,
  lpServiceStartName, lpPassword, lpDisplayName: PWChar): BOOL; stdcall; external advapi;
function ChangeServiceConfig2W(hService: TWinHandle; dwInfoLevel: DWORD; lpInfo: Pointer): BOOL;
  stdcall; external advapi;
function QueryServiceConfigW(hService: TWinHandle; lpServiceConfig: Pointer; cbBufSize: DWORD;
  var pcbBytesNeeded: DWORD): BOOL; stdcall; external advapi;
function DeleteService(hService: TWinHandle): BOOL; stdcall; external advapi;
function StartServiceW(hService: TWinHandle; dwNumServiceArgs: DWORD; lpServiceArgVectors: Pointer): BOOL;
  stdcall; external advapi;
function ControlService(hService: TWinHandle; dwControl: DWORD; var lpServiceStatus: TServiceStatus): BOOL;
  stdcall; external advapi;
function QueryServiceStatus(hService: TWinHandle; var lpServiceStatus: TServiceStatus): BOOL;
  stdcall; external advapi;
function CloseServiceHandle(hSCObject: TWinHandle): BOOL; stdcall; external advapi;
function StartServiceCtrlDispatcherW(lpServiceStartTable: Pointer): BOOL; stdcall; external advapi;
function RegisterServiceCtrlHandlerExW(lpServiceName: PWChar; lpHandlerProc, lpContext: Pointer): TWinHandle;
  stdcall; external advapi;
function SetServiceStatus(hServiceStatus: TWinHandle; var lpServiceStatus: TServiceStatus): BOOL;
  stdcall; external advapi;
function ConvertStringSecurityDescriptorToSecurityDescriptorW(StringSecurityDescriptor: PWChar;
  StringSDRevision: DWORD; var SecurityDescriptor: Pointer; SecurityDescriptorSize: Pointer): BOOL;
  stdcall; external advapi;
function SetFileSecurityW(lpFileName: PWChar; SecurityInformation: DWORD; pSecurityDescriptor: Pointer): BOOL;
  stdcall; external advapi;

function GetLastError: DWORD; stdcall; external kernel;
function LocalFree(hMem: Pointer): Pointer; stdcall; external kernel;
procedure ExitProcess(uExitCode: Cardinal); stdcall; external kernel;
function GetModuleFileNameW(hModule: TWinHandle; lpFilename: PWChar; nSize: DWORD): DWORD;
  stdcall; external kernel;
function GetEnvironmentVariableW(lpName, lpBuffer: PWChar; nSize: DWORD): DWORD; stdcall; external kernel;
function CreateDirectoryW(lpPathName: PWChar; lpSecurityAttributes: Pointer): BOOL; stdcall; external kernel;
function CreateFileW(lpFileName: PWChar; dwDesiredAccess, dwShareMode: DWORD; lpSecurityAttributes: Pointer;
  dwCreationDisposition, dwFlagsAndAttributes: DWORD; hTemplateFile: TWinHandle): TWinHandle;
  stdcall; external kernel;
function WriteFile(hFile: TWinHandle; lpBuffer: Pointer; nNumberOfBytesToWrite: DWORD;
  var lpNumberOfBytesWritten: DWORD; lpOverlapped: Pointer): BOOL; stdcall; external kernel;
function GetFileSizeEx(hFile: TWinHandle; var lpFileSize: Int64): BOOL; stdcall; external kernel;
function CloseHandle(hObject: TWinHandle): BOOL; stdcall; external kernel;
function MoveFileExW(lpExistingFileName, lpNewFileName: PWChar; dwFlags: DWORD): BOOL; stdcall; external kernel;
procedure Sleep(dwMilliseconds: DWORD); stdcall; external kernel;

{ ---- strings: Delphi's string is UTF-16, the one of FPC holds UTF-8 ---- }

function Wide(const s: string): UnicodeString;
begin
{$IFDEF FPC}
  result := UTF8Decode(s);
{$ELSE}
  result := s;
{$ENDIF}
end;

function Narrow(const s: UnicodeString): string;
begin
{$IFDEF FPC}
  result := UTF8Encode(s);
{$ELSE}
  result := s;
{$ENDIF}
end;

function EnvW(const Name: UnicodeString): UnicodeString;
var
  buf: array[0..1023] of WideChar;
  n: DWORD;
begin
  n := GetEnvironmentVariableW(PWChar(Name), @buf[0], Length(buf));
  if (n = 0) or (n >= DWORD(Length(buf))) then exit('');
  SetString(result, PWChar(@buf[0]), n);
end;

function ExePath: UnicodeString;
var
  buf: array[0..32767] of WideChar;
  n: DWORD;
begin
  n := GetModuleFileNameW(0, @buf[0], Length(buf));
  SetString(result, PWChar(@buf[0]), n);
end;

function LogFolder: UnicodeString;
begin
  result := EnvW('ProgramData');
  if result = '' then result := 'C:\ProgramData';
  result := result + '\abdecker';
end;

function LogFile: UnicodeString;
begin
  result := LogFolder + '\serve.log';
end;

function ErrorText(Code: DWORD): string;
begin
  result := Trim(SysErrorMessage(Code));
  if result = '' then result := 'Windows error ' + IntToStr(Code);
end;

procedure Fail(const What: string; Code: DWORD);
begin
  if Code = ERROR_ACCESS_DENIED then begin
    Writeln(ErrOutput, 'Error: ', What, ': this needs administrator rights (a terminal "as administrator")');
  end else begin
    Writeln(ErrOutput, 'Error: ', What, ': ', ErrorText(Code));
  end;
end;

{ ---- the service itself (run) ---- }

var
  ServeOpt: THttpOptions;
  StatusHandle: TWinHandle;
  Status: TServiceStatus;
  LogHandle: TWinHandle = INVALID_HANDLE;
  LogSize: Int64;
  LogLock: TCriticalSection;

procedure ReportStatus(State, ExitCode, WaitHint: DWORD);
begin
  Status.dwServiceType := SERVICE_WIN32_OWN_PROCESS;
  Status.dwCurrentState := State;
  if State = SERVICE_RUNNING then begin
    Status.dwControlsAccepted := SERVICE_ACCEPT_STOP or SERVICE_ACCEPT_SHUTDOWN;
  end else begin
    Status.dwControlsAccepted := 0;
  end;

  if ExitCode <> 0 then begin
    Status.dwWin32ExitCode := ERROR_SERVICE_SPECIFIC_ERROR;
    Status.dwServiceSpecificExitCode := ExitCode;
  end else begin
    Status.dwWin32ExitCode := 0;
    Status.dwServiceSpecificExitCode := 0;
  end;

  Status.dwWaitHint := WaitHint;
  if (State = SERVICE_RUNNING) or (State = SERVICE_STOPPED) then begin
    Status.dwCheckPoint := 0;
  end else begin
    Inc(Status.dwCheckPoint);
  end;

  SetServiceStatus(StatusHandle, Status);
end;

procedure OpenLog;
begin
  LogHandle := CreateFileW(PWChar(LogFile), FILE_APPEND_DATA, FILE_SHARE_READ or FILE_SHARE_WRITE or
    FILE_SHARE_DELETE, nil, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
  LogSize := 0;
  if LogHandle <> INVALID_HANDLE then GetFileSizeEx(LogHandle, LogSize);
end;

{ one line into the log; full: the old log becomes serve.log.1. Without a log
  (the folder is missing or not writable) the lines are lost }
procedure ServiceLog(const Line: string);
var
  b: TBytes;
  written: DWORD;
begin
  b := Utf8Bytes(Line + #13#10);
  LogLock.Enter;
  try
    if (LogHandle <> INVALID_HANDLE) and (LogSize + Length(b) > LogMaxSize) then begin
      CloseHandle(LogHandle);
      MoveFileExW(PWChar(LogFile), PWChar(LogFile + '.1'), MOVEFILE_REPLACE_EXISTING);
      OpenLog;
    end;

    if LogHandle = INVALID_HANDLE then exit;
    written := 0;
    WriteFile(LogHandle, @b[0], Length(b), written, nil);
    Inc(LogSize, written);
  finally
    LogLock.Leave;
  end;
end;

procedure Note(const Text: string);
begin
  ServiceLog(FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + ' ' + Text);
end;

procedure ServerReady;
begin
  ReportStatus(SERVICE_RUNNING, 0, 0);
end;

type
  { the server; RunServer returns only if it cannot start (the port is in use) }
  TServerThread = class(TThread)
  protected
    procedure Execute; override;
  end;

var
  StopEvent: TEvent;
  ServerResult: Integer;

procedure TServerThread.Execute;
begin
  ServerResult := RunServer(ServeOpt, false);
  StopEvent.SetEvent;
end;

{ Runs in the thread of the dispatcher and must return: ending the process
  here cuts the connection to the service manager, and "sc stop" or the
  services console report an error ("the pipe has been ended", IJ's test,
  2026-12-18). ServiceMain does the rest. }
function ServiceHandler(dwControl, dwEventType: DWORD; lpEventData, lpContext: Pointer): DWORD; stdcall;
begin
  result := NO_ERROR;
  case dwControl of
    SERVICE_CONTROL_STOP, SERVICE_CONTROL_SHUTDOWN: begin
      ReportStatus(SERVICE_STOP_PENDING, 0, 3000);
      StopEvent.SetEvent;
    end;
    SERVICE_CONTROL_INTERROGATE: ;
  else
    result := ERROR_CALL_NOT_IMPLEMENTED;
  end;
end;

procedure ServiceMain(dwNumServicesArgs: DWORD; lpServiceArgVectors: Pointer); stdcall;
begin
  StatusHandle := RegisterServiceCtrlHandlerExW(ServiceName, @ServiceHandler, nil);
  if StatusHandle = 0 then exit;
  ReportStatus(SERVICE_START_PENDING, 0, 10000);
  ServeOpt.LogLine := ServiceLog;
  ServeOpt.Ready := ServerReady;
  ServerResult := 0;
  StopEvent := TEvent.Create(nil, true, false, '');
  TServerThread.Create(false);
  // until stopped, or the server could not start
  StopEvent.WaitFor(Forever);
  if ServerResult = 0 then Note('stopped');
  ReportStatus(SERVICE_STOPPED, ServerResult, 0);
  // the server thread does not end by itself; requests still running are cut off
  ExitProcess(ServerResult);
end;

function RunAsService(const o: TCliOptions): Integer;
var
  table: array[0..1] of TServiceTableEntry;
  err: DWORD;
begin
  ServeOpt := ServeOptions(o);
  LogLock := TCriticalSection.Create;
  // first thing in the log: if Windows reports a timeout, did the process get this far?
  OpenLog;
  Note('starting');
  table[0].lpServiceName := ServiceName;
  table[0].lpServiceProc := @ServiceMain;
  table[1].lpServiceName := nil;
  table[1].lpServiceProc := nil;
  if StartServiceCtrlDispatcherW(@table[0]) then exit(0);

  err := GetLastError;
  Note('no connection to the service manager: ' + ErrorText(err));
  if err = ERROR_FAILED_SERVICE_CONTROLLER_CONNECT then begin
    Writeln(ErrOutput, 'Error: "service run" is started by Windows as the service; by hand, run "abdecker serve"');
  end else begin
    Fail('the service could not start', err);
  end;

  result := 2;
end;

{ ---- managing the service ---- }

function Quote(const s: UnicodeString): UnicodeString;
begin
  result := '"' + s + '"';
end;

{ the options of serve that were given, for the command line of the service }
function ServeArgs(const o: TCliOptions): UnicodeString;
begin
  result := '';
  if o.Host <> '' then result := result + ' --host ' + Quote(Wide(o.Host));
  if o.Port <> 0 then result := result + ' --port ' + IntToStr(o.Port);
  if o.MaxSize <> 0 then result := result + ' --max-size ' + IntToStr(o.MaxSize);
  if o.Workers <> 0 then result := result + ' --workers ' + IntToStr(o.Workers);
  if o.Queue <> 0 then result := result + ' --queue ' + IntToStr(o.Queue);
  if o.Timeout <> 0 then result := result + ' --timeout ' + IntToStr(o.Timeout);
  if o.Quiet then result := result + ' --quiet';
end;

{ whether Path lies in the folder Dir (or below) }
function InFolder(const Path: UnicodeString; Dir: UnicodeString): Boolean;
begin
  if Dir = '' then exit(false);
  if Dir[Length(Dir)] <> '\' then Dir := Dir + '\';
  result := WideSameText(Copy(Path, 1, Length(Dir)), Dir);
end;

{ whether Path lies in Program Files (only administrators may write there) }
function InProgramFiles(const Path: UnicodeString): Boolean;
const
  Vars: array[0..2] of UnicodeString = ('ProgramFiles', 'ProgramFiles(x86)', 'ProgramW6432');
var
  v: UnicodeString;
begin
  for v in Vars do begin
    if InFolder(Path, EnvW(v)) then exit(true);
  end;

  result := false;
end;

{ whether Path lies in the user folders (C:\Users): only the user, the system and
  administrators may read there, Local Service may not }
function InUserFolders(const Path: UnicodeString): Boolean;
var
  profile: UnicodeString;
  i: Integer;
begin
  profile := EnvW('USERPROFILE');
  i := Length(profile);
  while (i > 0) and (profile[i] <> '\') do Dec(i);
  result := (i > 0) and InFolder(Path, Copy(profile, 1, i - 1));
end;

function StateText(State: DWORD): string;
begin
  case State of
    SERVICE_STOPPED: result := 'stopped';
    SERVICE_START_PENDING: result := 'starting';
    SERVICE_STOP_PENDING: result := 'stopping';
    SERVICE_RUNNING: result := 'running';
  else
    result := 'state ' + IntToStr(State);
  end;
end;

{ waits up to Seconds until the service leaves the pending state Pending }
function WaitWhile(svc: TWinHandle; Pending: DWORD; Seconds: Integer): DWORD;
var
  st: TServiceStatus;
  i: Integer;
begin
  result := 0;
  for i := 1 to Seconds * 4 do begin
    if not QueryServiceStatus(svc, st) then exit;
    result := st.dwCurrentState;
    if result <> Pending then exit;
    Sleep(250);
  end;
end;

{ stops the service if it runs; false: it does not stop }
function StopService(svc: TWinHandle): Boolean;
var
  st: TServiceStatus;
begin
  if not QueryServiceStatus(svc, st) then exit(false);
  if st.dwCurrentState = SERVICE_STOPPED then exit(true);
  if not ControlService(svc, SERVICE_CONTROL_STOP, st) and (GetLastError <> ERROR_SERVICE_NOT_ACTIVE) then begin
    exit(false);
  end;

  result := WaitWhile(svc, SERVICE_STOP_PENDING, 15) = SERVICE_STOPPED;
end;

{ starts the service and waits until it runs; prints what went wrong }
function StartAndWait(svc: TWinHandle): Boolean;
var
  err: DWORD;
begin
  if not StartServiceW(svc, 0, nil) then begin
    err := GetLastError;
    if err = ERROR_SERVICE_ALREADY_RUNNING then exit(true);
    if err = ERROR_ACCESS_DENIED then begin
      // the handle may start it: so it is Local Service that cannot read the exe
      Writeln(ErrOutput, 'Error: the service could not start: Local Service has no access to ', Narrow(ExePath));
      Writeln(ErrOutput, 'Install abdecker for all users (Program Files).');
    end else begin
      Fail('the service could not start', err);
    end;

    exit(false);
  end;

  result := WaitWhile(svc, SERVICE_START_PENDING, 15) = SERVICE_RUNNING;
  if not result then begin
    Writeln(ErrOutput, 'Error: the service did not start; see ', Narrow(LogFile));
  end;
end;

{ the folder of the log, writable for Local Service }
procedure MakeLogFolder;
var
  sd: Pointer;
  sa: TSecurityAttributes;
begin
  sd := nil;
  if not ConvertStringSecurityDescriptorToSecurityDescriptorW(LogFolderSddl, 1, sd, nil) then exit;
  try
    sa.nLength := SizeOf(sa);
    sa.lpSecurityDescriptor := sd;
    sa.bInheritHandle := false;
    if not CreateDirectoryW(PWChar(LogFolder), @sa) and (GetLastError = ERROR_ALREADY_EXISTS) then begin
      SetFileSecurityW(PWChar(LogFolder), DACL_SECURITY_INFORMATION, sd);
    end;
  finally
    LocalFree(sd);
  end;
end;

function ServiceUrl(const o: TCliOptions): string;
var
  h: THttpOptions;
begin
  h := ServeOptions(o);
  result := Format('http://%s:%d', [h.Host, h.Port]);
end;

function Install(const o: TCliOptions): Integer;
var
  exe, cmd, descr: UnicodeString;
  scm, svc: TWinHandle;
  d: TServiceDescription;
  actions: array[0..2] of TScAction;
  fa: TServiceFailureActions;
  ok, created: Boolean;
begin
  exe := ExePath;
  if InUserFolders(exe) then begin
    Writeln(ErrOutput, 'Error: ', Narrow(exe), ' is in a user folder, where the service (Local Service)');
    Writeln(ErrOutput, 'cannot read it. Install abdecker for all users (the setup offers it) and run');
    Writeln(ErrOutput, '"abdecker service install" from there.');
    exit(1);
  end;

  if not o.Force and not InProgramFiles(exe) then begin
    Writeln(ErrOutput, 'Error: ', Narrow(exe), ' is not in Program Files.');
    Writeln(ErrOutput, 'A service must not run from a folder that users can write to. Install abdecker');
    Writeln(ErrOutput, 'for all users (the setup offers it) and run "abdecker service install" from');
    Writeln(ErrOutput, 'there, or use --force if the folder is protected.');
    exit(1);
  end;

  cmd :=Quote(exe) + ' service run' + ServeArgs(o);
  scm := OpenSCManagerW(nil, nil, SC_MANAGER_CONNECT or SC_MANAGER_CREATE_SERVICE);
  if scm = 0 then begin
    Fail('the service cannot be installed', GetLastError);
    exit(1);
  end;

  try
    svc := OpenServiceW(scm, ServiceName, SERVICE_QUERY_STATUS or SERVICE_CHANGE_CONFIG or SERVICE_START or
      SERVICE_STOP);
    created := svc = 0;
    if not created then begin
      // installed already: the new command line, then start anew
      if not StopService(svc) then begin
        Fail('the running service does not stop', GetLastError);
        CloseServiceHandle(svc);
        exit(1);
      end;

      ok := ChangeServiceConfigW(svc, SERVICE_WIN32_OWN_PROCESS, SERVICE_AUTO_START, SERVICE_ERROR_NORMAL,
        PWChar(cmd), nil, nil, nil, ServiceAccount, '', DisplayName);
    end else begin
      svc := CreateServiceW(scm, ServiceName, DisplayName, SERVICE_QUERY_STATUS or SERVICE_CHANGE_CONFIG or
        SERVICE_START or SERVICE_STOP, SERVICE_WIN32_OWN_PROCESS, SERVICE_AUTO_START, SERVICE_ERROR_NORMAL,
        PWChar(cmd), nil, nil, nil, ServiceAccount, '');
      ok := svc <> 0;
    end;

    if not ok then begin
      Fail('the service cannot be installed', GetLastError);
      if svc <> 0 then CloseServiceHandle(svc);
      exit(1);
    end;

    try
      descr := 'REST/JSON server of abdecker for e-invoices (XRechnung, ZUGFeRD) on ' + Wide(ServiceUrl(o));
      d.lpDescription := PWChar(descr);
      ChangeServiceConfig2W(svc, SERVICE_CONFIG_DESCRIPTION, @d);

      // after a crash: start again after 5 s, twice; counted anew after a day
      actions[0].ActionType := SC_ACTION_RESTART;
      actions[0].Delay := 5000;
      actions[1].ActionType := SC_ACTION_RESTART;
      actions[1].Delay := 5000;
      actions[2].ActionType := SC_ACTION_NONE;
      actions[2].Delay := 0;
      fa.dwResetPeriod := 24 * 60 * 60;
      fa.lpRebootMsg := nil;
      fa.lpCommand := nil;
      fa.cActions := Length(actions);
      fa.lpsaActions := @actions[0];
      ChangeServiceConfig2W(svc, SERVICE_CONFIG_FAILURE_ACTIONS, @fa);

      MakeLogFolder;
      // does not start: it stays installed, to look into it (e.g. another account)
      if not StartAndWait(svc) then begin
        Writeln(ErrOutput, 'The service is installed but not running. More in the log and in the event');
        Writeln(ErrOutput, 'viewer (Windows logs, System). "abdecker service uninstall" removes it.');
        exit(1);
      end;
    finally
      CloseServiceHandle(svc);
    end;
  finally
    CloseServiceHandle(scm);
  end;

  Writeln('Service "', ServiceName, '" installed and running on ', ServiceUrl(o));
  Writeln('Log: ', Narrow(LogFile));
  result := 0;
end;

{ opens the service; prints why not. NotInstalled: it does not exist }
function OpenSvc(Access: DWORD; out scm, svc: TWinHandle; out NotInstalled: Boolean): Boolean;
var
  err: DWORD;
begin
  NotInstalled := false;
  svc := 0;
  scm := OpenSCManagerW(nil, nil, SC_MANAGER_CONNECT);
  if scm = 0 then begin
    Fail('no access to the services', GetLastError);
    exit(false);
  end;

  svc := OpenServiceW(scm, ServiceName, Access);
  if svc <> 0 then exit(true);

  err := GetLastError;
  CloseServiceHandle(scm);
  scm := 0;
  if err = ERROR_SERVICE_DOES_NOT_EXIST then begin
    NotInstalled := true;
  end else begin
    Fail('no access to the service', err);
  end;

  result := false;
end;

function Uninstall: Integer;
var
  scm, svc: TWinHandle;
  missing: Boolean;
begin
  if not OpenSvc(SERVICE_QUERY_STATUS or SERVICE_STOP or ACCESS_DELETE, scm, svc, missing) then begin
    if missing then begin
      Writeln('Service "', ServiceName, '" is not installed');
      exit(0);
    end;

    exit(1);
  end;

  try
    if not StopService(svc) then begin
      Fail('the service does not stop', GetLastError);
      exit(1);
    end;

    if not DeleteService(svc) then begin
      Fail('the service cannot be removed', GetLastError);
      exit(1);
    end;
  finally
    CloseServiceHandle(svc);
    CloseServiceHandle(scm);
  end;

  Writeln('Service "', ServiceName, '" removed');
  result := 0;
end;

function StartStop(Start: Boolean): Integer;
var
  scm, svc: TWinHandle;
  missing: Boolean;
begin
  if not OpenSvc(SERVICE_QUERY_STATUS or SERVICE_START or SERVICE_STOP, scm, svc, missing) then begin
    if missing then begin
      Writeln(ErrOutput, 'Error: service "', ServiceName, '" is not installed ("abdecker service install")');
    end;

    exit(1);
  end;

  try
    if Start then begin
      if not StartAndWait(svc) then exit(1);
      Writeln('Service "', ServiceName, '" running');
    end else begin
      if not StopService(svc) then begin
        Fail('the service does not stop', GetLastError);
        exit(1);
      end;

      Writeln('Service "', ServiceName, '" stopped');
    end;
  finally
    CloseServiceHandle(svc);
    CloseServiceHandle(scm);
  end;

  result := 0;
end;

function ShowStatus: Integer;
var
  scm, svc: TWinHandle;
  missing: Boolean;
  st: TServiceStatus;
  need: DWORD;
  buf: TBytes;
  cfg: PQueryServiceConfig;
begin
  if not OpenSvc(SERVICE_QUERY_STATUS or SERVICE_QUERY_CONFIG, scm, svc, missing) then begin
    if missing then Writeln('Service "', ServiceName, '": not installed');
    exit(1);
  end;

  try
    if not QueryServiceStatus(svc, st) then begin
      Fail('the state of the service is unknown', GetLastError);
      exit(1);
    end;

    Writeln('Service "', ServiceName, '": ', StateText(st.dwCurrentState));
    need := 0;
    QueryServiceConfigW(svc, nil, 0, need);
    if need > 0 then begin
      SetLength(buf, need);
      if QueryServiceConfigW(svc, @buf[0], need, need) then begin
        cfg := PQueryServiceConfig(@buf[0]);
        Writeln('Command: ', Narrow(cfg^.lpBinaryPathName));
      end;
    end;

    Writeln('Log: ', Narrow(LogFile));
    if st.dwCurrentState = SERVICE_RUNNING then result := 0 else result := 1;
  finally
    CloseServiceHandle(svc);
    CloseServiceHandle(scm);
  end;
end;

{$ENDIF}

function RunService(const o: TCliOptions): Integer;
var
  sub: string;
  known: Boolean;
  s: string;
begin
  if Length(o.Positional) <> 1 then exit(UsageError('service'));
  sub := LowerCase(o.Positional[0]);
  known := false;
  for s in Subcommands do begin
    if s = sub then known := true;
  end;

  if not known then begin
    Writeln(ErrOutput, 'Error: unknown subcommand "', o.Positional[0], '"');
    exit(UsageError('service'));
  end;

  // options of serve only where they are used
  if (sub <> 'install') and (sub <> 'run') and ((o.Host <> '') or (o.Port <> 0) or (o.MaxSize <> 0) or
    (o.Workers <> 0) or (o.Queue <> 0) or (o.Timeout <> 0) or o.Quiet) then begin
    Writeln(ErrOutput, 'Error: the options of serve go with "service install"');
    exit(UsageError('service'));
  end;

{$IFDEF MSWINDOWS}
  if sub = 'install' then begin
    result := Install(o);
  end else if sub = 'uninstall' then begin
    result := Uninstall;
  end else if sub = 'start' then begin
    result := StartStop(true);
  end else if sub = 'stop' then begin
    result := StartStop(false);
  end else if sub = 'status' then begin
    result := ShowStatus;
  end else begin
    result := RunAsService(o);
  end;
{$ELSE}
  Writeln(ErrOutput, 'Error: "abdecker service" is for Windows. Elsewhere run "abdecker serve" as a');
  Writeln(ErrOutput, 'systemd service (see the README).');
  result := 2;
{$ENDIF}
end;

end.
