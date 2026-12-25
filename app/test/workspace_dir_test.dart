// **The dev build must not open a workspace it did not create.**
//
// The dev installer is a second Openote on the same machine, and it shares a
// Documents folder with any normal Openote installation. Before 07c6ccc0,
// `resolveWorkspaceDir` adopted `Documents\Openote` when a workspace was
// already there — so the dev build would open somebody's real notebooks, and
// the first save would write into a workspace it did not make. 07c6ccc0
// removed that branch; this test is the check that the branch is gone from the
// code that ships, rather than a reading of the source saying so.
//
// It calls the real `Repository.resolveWorkspaceDir`, with path_provider
// answered by a fake that points "app data" and "Documents" at two temporary
// folders, and covers the four states the machine can be in.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'package:openote/store/repository.dart';

/// Answers path_provider's two folder questions with folders we control.
///
/// `MockPlatformInterfaceMixin` is what lets this stand in for the real
/// platform implementation: `PathProviderPlatform.instance =` verifies a token
/// that only a platform class carries, and the mixin is the supported way for
/// a test double to pass that check.
class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider({required this.support, required this.documents});

  final String support;
  final String documents;

  @override
  Future<String?> getApplicationSupportPath() async => support;

  @override
  Future<String?> getApplicationDocumentsPath() async => documents;
}

void main() {
  late Directory tmp;
  late String supportRoot;
  late String documentsRoot;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('onote_workspace_dir_');
    // The shape a Windows install has: app data under the roaming profile,
    // Documents beside it. Two roots, both real directories.
    supportRoot = p.join(tmp.path, 'Roaming', 'org.openote', 'openote-dev');
    documentsRoot = p.join(tmp.path, 'Documents');
    Directory(supportRoot).createSync(recursive: true);
    Directory(documentsRoot).createSync(recursive: true);
    PathProviderPlatform.instance =
        _FakePathProvider(support: supportRoot, documents: documentsRoot);
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// `<root>\Openote`, which is what `resolveWorkspaceDir` joins on.
  Directory workspaceIn(String root) => Directory(p.join(root, 'Openote'));

  /// The one thing that makes a folder a workspace: the registry file.
  void seedWorkspace(Directory dir) {
    dir.createSync(recursive: true);
    File(p.join(dir.path, 'workspace.json'))
        .writeAsStringSync('{"notebooks": []}');
  }

  String norm(String path) => p.normalize(path);

  test('a workspace in Documents is NOT adopted when app data has none',
      () async {
    // The case Moaz asked about: a normal installation's notes are sitting in
    // Documents\Openote, and this dev build has never run before.
    seedWorkspace(workspaceIn(documentsRoot));

    final dir = await Repository.resolveWorkspaceDir();

    expect(norm(dir.path), norm(workspaceIn(supportRoot).path),
        reason: 'the dev build must use its own app-data workspace');
    expect(norm(dir.path), isNot(norm(workspaceIn(documentsRoot).path)),
        reason: 'the dev build opened the Documents workspace — that is a '
            'normal installation\'s notes, and the first save would write '
            'into a workspace this build did not create');
  });

  test('an app-data workspace is used when it is already there', () async {
    seedWorkspace(workspaceIn(supportRoot));

    final dir = await Repository.resolveWorkspaceDir();

    expect(norm(dir.path), norm(workspaceIn(supportRoot).path));
  });

  test('both present: app data wins', () async {
    seedWorkspace(workspaceIn(supportRoot));
    seedWorkspace(workspaceIn(documentsRoot));

    final dir = await Repository.resolveWorkspaceDir();

    expect(norm(dir.path), norm(workspaceIn(supportRoot).path),
        reason: 'app data is checked first and must stay the answer when both '
            'folders hold a workspace');
  });

  test('neither present: app data is created, Documents is not', () async {
    final dir = await Repository.resolveWorkspaceDir();

    expect(norm(dir.path), norm(workspaceIn(supportRoot).path));
    expect(workspaceIn(supportRoot).existsSync(), isTrue,
        reason: 'a fresh install has to end up with a folder it can write to');
    expect(workspaceIn(documentsRoot).existsSync(), isFalse,
        reason: 'a fresh dev install must not create Documents\\Openote — '
            'that is where a normal installation keeps its notes');
  });
}
