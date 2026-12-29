import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:ruyi_desktop/core/host/daemon_manager.dart';

Future<File> _createExecutable(String path) async {
  final f = File(path);
  await f.parent.create(recursive: true);
  await f.writeAsString('#!/bin/sh\nexit 0\n');
  await Process.run('chmod', ['755', path]);
  return f;
}

void main() {
  test('resolveBinaries finds embedded binaries in macOS .app Resources/bin', () async {
    final tmp = await Directory.systemTemp.createTemp('ruyi_bin_bundle_');
    addTearDown(() => tmp.delete(recursive: true));

    final appRoot = p.join(tmp.path, 'DerivedData', 'Ruyi.app');
    final execPath = p.join(appRoot, 'Contents', 'MacOS', 'Ruyi');
    await _createExecutable(execPath);
    final bundledHost = await _createExecutable(
      p.join(appRoot, 'Contents', 'Resources', 'bin', 'ruyi-host'),
    );
    final bundledKernel = await _createExecutable(
      p.join(appRoot, 'Contents', 'Resources', 'bin', 'ruyi_kernel'),
    );

    final resolved = HostDaemonManager.resolveBinaries(
      env: const {'PATH': ''},
      executablePath: execPath,
      workingDirectory: '/',
    );

    expect(resolved.hostBinary, bundledHost.path);
    expect(resolved.kernelBinary, bundledKernel.path);
  });

  test('resolveBinaries walks up 10+ levels from flutter build macos .app bundle', () async {
    final tmp = await Directory.systemTemp.createTemp('ruyi_bin_deep_');
    addTearDown(() => tmp.delete(recursive: true));

    final probeHost = await _createExecutable(
      p.join(tmp.path, '.probe-out', 'ruyi-host'),
    );
    final execPath = p.join(
      tmp.path,
      'clients',
      'desktop',
      'build',
      'macos',
      'Build',
      'Products',
      'Debug',
      'Ruyi.app',
      'Contents',
      'MacOS',
      'Ruyi',
    );
    await _createExecutable(execPath);

    final resolved = HostDaemonManager.resolveBinaries(
      env: const {'PATH': ''},
      executablePath: execPath,
      workingDirectory: '/',
    );

    expect(resolved.hostBinary, probeHost.path);
  });

  test('resolveBinaries falls back to workspaceRoot .probe-out when launched from outside repo', () async {
    final tmp = await Directory.systemTemp.createTemp('ruyi_bin_ws_');
    addTearDown(() => tmp.delete(recursive: true));

    final workspace = p.join(tmp.path, 'repo');
    final probeHost = await _createExecutable(
      p.join(workspace, '.probe-out', 'ruyi-host'),
    );
    final outsideExec = p.join(tmp.path, 'DerivedData', 'Ruyi.app', 'Contents', 'MacOS', 'Ruyi');
    await _createExecutable(outsideExec);

    final resolved = HostDaemonManager.resolveBinaries(
      env: const {'PATH': ''},
      executablePath: outsideExec,
      workingDirectory: '/',
      workspaceRoot: workspace,
    );

    expect(resolved.hostBinary, probeHost.path);
  });

  test('resolveBinaries prefers RUYI_HOST_BIN and RUYI_KERNEL_BIN env overrides', () async {
    final tmp = await Directory.systemTemp.createTemp('ruyi_bin_env_');
    addTearDown(() => tmp.delete(recursive: true));

    final appRoot = p.join(tmp.path, 'Ruyi.app');
    final execPath = p.join(appRoot, 'Contents', 'MacOS', 'Ruyi');
    await _createExecutable(execPath);
    await _createExecutable(p.join(appRoot, 'Contents', 'Resources', 'bin', 'ruyi-host'));
    final envHost = await _createExecutable(p.join(tmp.path, 'custom-host'));
    final envKernel = await _createExecutable(p.join(tmp.path, 'custom-kernel'));

    final resolved = HostDaemonManager.resolveBinaries(
      env: {
        'PATH': '',
        'RUYI_HOST_BIN': envHost.path,
        'RUYI_KERNEL_BIN': envKernel.path,
      },
      executablePath: execPath,
      workingDirectory: '/',
    );

    expect(resolved.hostBinary, envHost.path);
    expect(resolved.kernelBinary, envKernel.path);
  });
}
