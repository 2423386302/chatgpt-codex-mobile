#!/usr/bin/env node
// Source/packaging contracts only. This does not replace xcodebuild or device tests.
import assert from 'node:assert/strict';
import { existsSync, lstatSync, readFileSync, readdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const repository = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const remote = join(repository, 'codex-remote');
const required = [
  'host/package.json', 'host/src/main.mjs', 'host/src/protocol.mjs',
  'host/src/security.mjs', 'host/src/server.mjs', 'host/.gitignore',
  'ios/ChatGPTRemote/Info.plist',
  'ios/ChatGPTRemote.xcodeproj/project.pbxproj',
  'ios/ChatGPTRemote.xcodeproj/xcshareddata/xcschemes/ChatGPTRemote.xcscheme',
  'scripts/build-ipa.sh', 'tests/ios-model-smoke.swift',
  'Start-LAN.ps1', 'Start-LAN.cmd', 'tests/simulator-ui.sh',
  'Start-Host.ps1', 'Start-Host.cmd', 'README.md', 'NOTICE.md', 'LICENSE',
];

function file(relative, base = remote) {
  const path = join(base, relative);
  assert.ok(existsSync(path), `Missing required file: ${relative}`);
  const stat = lstatSync(path);
  assert.ok(stat.isFile() && !stat.isSymbolicLink(), `Expected regular source file: ${relative}`);
  assert.ok(stat.size > 0, `Empty required file: ${relative}`);
  return path;
}
function text(relative, base = remote) { return readFileSync(file(relative, base), 'utf8'); }
function checked(command, args) {
  const result = spawnSync(command, args, { encoding: 'utf8', timeout: 30_000, windowsHide: true });
  assert.equal(result.status, 0, `${command} ${args.join(' ')} failed: ${result.error?.message ?? result.stderr}`);
  return result.stdout;
}
function directoriesOnly(path) {
  assert.ok(existsSync(path) && lstatSync(path).isDirectory() && !lstatSync(path).isSymbolicLink(), `Expected directory: ${path}`);
}

for (const entry of required) file(entry);
directoriesOnly(join(remote, 'host/test'));
directoriesOnly(join(remote, 'ios/ChatGPTRemote'));
const testFiles = readdirSync(join(remote, 'host/test')).filter(name => name.endsWith('.test.mjs'));
assert.ok(testFiles.length > 0, 'No host tests would run in the IPA workflow');

const manifest = JSON.parse(text('host/package.json'));
assert.equal(manifest.type, 'module');
assert.equal(manifest.private, true, 'The companion is not an npm publication');
assert.ok(manifest.engines?.node?.includes('24'), 'The host must state its Node 24 requirement');
assert.equal(manifest.scripts?.test, 'node --test test/*.test.mjs');
for (const key of ['dependencies', 'devDependencies', 'optionalDependencies']) {
  assert.equal(Object.keys(manifest[key] ?? {}).length, 0, `Offline host checks require no ${key}`);
}
for (const directory of ['host/src', 'host/test']) {
  for (const name of readdirSync(join(remote, directory)).filter(name => name.endsWith('.mjs'))) {
    checked(process.execPath, ['--check', file(`${directory}/${name}`)]);
  }
}
assert.match(text('host/.gitignore'), /(?:^|\n)\/?\.state\/?(?:\n|$)/, 'Pairing state must be ignored');

// Resolve source-phase build IDs to actual Swift file references. A filename in
// a comment alone cannot make an omitted file pass this check.
const project = text('ios/ChatGPTRemote.xcodeproj/project.pbxproj');
const objects = new Map([...project.matchAll(/\b([A-F0-9]{24})\s*(?:\/\*[\s\S]*?\*\/)?\s*=\s*\{([\s\S]*?)\};/g)]
  .map(match => [match[1], match[2]]));
const sourcePhases = [...objects.values()].filter(body => /\bisa\s*=\s*PBXSourcesBuildPhase\s*;/.test(body));
assert.equal(sourcePhases.length, 1, 'Expected one native app source phase');
const sourceList = /\bfiles\s*=\s*\(([\s\S]*?)\);/.exec(sourcePhases[0]);
assert.ok(sourceList, 'Source phase has no files list');
const buildIds = sourceList[1].replace(/\/\*[\s\S]*?\*\//g, '').match(/\b[A-F0-9]{24}\b/g) ?? [];
const compiledSwift = [];
for (const id of buildIds) {
  const build = objects.get(id);
  assert.ok(build && /\bisa\s*=\s*PBXBuildFile\s*;/.test(build), `Unknown source build object: ${id}`);
  const referenceId = /\bfileRef\s*=\s*([A-F0-9]{24})/.exec(build)?.[1];
  const reference = objects.get(referenceId);
  assert.ok(reference && /\bisa\s*=\s*PBXFileReference\s*;/.test(reference), `Unknown source file reference: ${id}`);
  const path = /\bpath\s*=\s*(?:"([^"]+)"|([^;\s]+))\s*;/.exec(reference);
  const name = path?.[1] ?? path?.[2];
  assert.ok(name && /^[A-Za-z0-9_-]+\.swift$/.test(name), `Expected a local Swift source path: ${name}`);
  file(`ios/ChatGPTRemote/${name}`);
  compiledSwift.push(name);
}
const swiftFiles = readdirSync(join(remote, 'ios/ChatGPTRemote')).filter(name => name.endsWith('.swift')).sort();
assert.ok(swiftFiles.length >= 5, 'Native client sources are incomplete');
assert.deepEqual(compiledSwift.sort(), swiftFiles, 'Every Swift source must occur exactly once in the native source phase');

const catalog = 'ios/ChatGPTRemote/Assets.xcassets';
directoriesOnly(join(remote, catalog));
assert.equal(JSON.parse(text(`${catalog}/Contents.json`)).info?.version, 1, 'Asset catalog metadata is invalid');
const appIcon = `${catalog}/AppIcon.appiconset`;
const iconContents = JSON.parse(text(`${appIcon}/Contents.json`));
assert.equal(iconContents.info?.version, 1, 'App icon metadata is invalid');
assert.ok(Array.isArray(iconContents.images) && iconContents.images.some(image => image.filename), 'App icon has no image files');
for (const image of iconContents.images) {
  if (!image.filename) continue;
  assert.match(image.filename, /^[A-Za-z0-9_.-]+\.png$/, 'App icons must reference local PNG files');
  const png = readFileSync(file(`${appIcon}/${image.filename}`));
  assert.ok(png.length >= 24 && png.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10])) && png.toString('ascii', 12, 16) === 'IHDR', `Invalid PNG icon: ${image.filename}`);
  const size = /^(\d+(?:\.\d+)?)x(\d+(?:\.\d+)?)$/.exec(image.size ?? '');
  const scale = /^(\d+)x$/.exec(image.scale ?? '1x');
  assert.ok(size && scale, `Invalid declared icon dimensions: ${image.filename}`);
  assert.equal(png.readUInt32BE(16), Number(size[1]) * Number(scale[1]), `Wrong PNG width: ${image.filename}`);
  assert.equal(png.readUInt32BE(20), Number(size[2]) * Number(scale[1]), `Wrong PNG height: ${image.filename}`);
}
const resources = [...objects.values()].filter(body => /\bisa\s*=\s*PBXResourcesBuildPhase\s*;/.test(body));
assert.equal(resources.length, 1, 'Expected one app resources phase');
const resourceList = /\bfiles\s*=\s*\(([\s\S]*?)\);/.exec(resources[0]);
assert.ok(resourceList, 'Resources phase has no files list');
const resourceIds = resourceList[1].replace(/\/\*[\s\S]*?\*\//g, '').match(/\b[A-F0-9]{24}\b/g) ?? [];
assert.ok(resourceIds.some(id => {
  const referenceId = /\bfileRef\s*=\s*([A-F0-9]{24})/.exec(objects.get(id) ?? '')?.[1];
  return /\bpath\s*=\s*"?Assets\.xcassets"?\s*;/.test(objects.get(referenceId) ?? '');
}), 'Asset catalog is not wired into the resources phase');
assert.match(project, /\bASSETCATALOG_COMPILER_APPICON_NAME\s*=\s*AppIcon\s*;/);

assert.match(project, /\bIPHONEOS_DEPLOYMENT_TARGET\s*=\s*16\.0\s*;/);
assert.match(project, /\bSWIFT_VERSION\s*=\s*5\.0\s*;/);
assert.match(project, /\bINFOPLIST_FILE\s*=\s*"?ChatGPTRemote\/Info\.plist"?\s*;/);
assert.match(project, /\bproductType\s*=\s*"com\.apple\.product-type\.application"\s*;/);

// Python's standard-library parsers validate real plist/XML syntax on Windows
// and macOS; regex checks are intentionally not presented as XML validation.
const python = process.platform === 'win32' ? 'python' : 'python3';
const parsed = JSON.parse(checked(python, ['-c', String.raw`
import json, plistlib, sys, xml.etree.ElementTree as ET
with open(sys.argv[1], 'rb') as stream:
    info = plistlib.load(stream)
scheme = ET.parse(sys.argv[2]).getroot()
refs = [node.attrib for node in scheme.iter('BuildableReference')]
print(json.dumps({'info': info, 'scheme': scheme.tag, 'references': refs}))
`, file('ios/ChatGPTRemote/Info.plist'), file('ios/ChatGPTRemote.xcodeproj/xcshareddata/xcschemes/ChatGPTRemote.xcscheme')]));
assert.equal(parsed.scheme, 'Scheme');
assert.ok(parsed.references.length > 0, 'Shared scheme has no buildable target');
for (const reference of parsed.references) {
  assert.equal(reference.ReferencedContainer, 'container:ChatGPTRemote.xcodeproj');
  assert.equal(reference.BuildableName, 'ChatGPTRemote.app');
  const target = objects.get(reference.BlueprintIdentifier);
  assert.ok(target && /\bisa\s*=\s*PBXNativeTarget\s*;/.test(target), 'Shared scheme references a missing native target');
}
assert.equal(parsed.info.CFBundleIdentifier, '$(PRODUCT_BUNDLE_IDENTIFIER)');
assert.equal(parsed.info.CFBundleExecutable, '$(EXECUTABLE_NAME)');
assert.equal(parsed.info.CFBundlePackageType, 'APPL');
assert.ok(parsed.info.NSLocalNetworkUsageDescription, 'LAN access needs a user-facing purpose');
assert.notEqual(parsed.info.NSAppTransportSecurity?.NSAllowsArbitraryLoads, true, 'Do not disable ATS globally');

assert.deepEqual(parsed.info.NSAppTransportSecurity, { NSAllowsLocalNetworking: true });
const hostViews = text('ios/ChatGPTRemote/HostViews.swift');
assert.match(hostViews, /Start-LAN\.cmd/);
assert.match(hostViews, /certificatePin: pin/);
assert.match(hostViews, /LAN_UI_TEST && targetEnvironment\(simulator\)/);
assert.notEqual(parsed.info.UIDesignRequiresCompatibility, true, 'Must not opt out of native Liquid Glass');
const design = text('ios/ChatGPTRemote/Preferences.swift');
const conversation = text('ios/ChatGPTRemote/ConversationView.swift');
assert.match(design, /case \.pink: return \.pink/);
assert.match(design, /@AppStorage\("ui.color"\)/);
assert.match(design, /\.buttonStyle\(\.glassProminent\)/);
assert.match(design, /GlassEffectContainer/);
assert.match(design, /accessibilityReduceTransparency/);
assert.match(conversation, /\.glassEffect\(/);
assert.match(conversation, /#available\(iOS 26/);
assert.doesNotMatch(conversation, /Color\.teal\b/);
assert.doesNotMatch(text('ios/ChatGPTRemote/ChatGPTRemoteApp.swift'), /\.tint\(\.teal\)/);
const pink = JSON.parse(text('ios/ChatGPTRemote/Localizable.xcstrings')).strings['粉色'].localizations;
assert.equal(pink.en.stringUnit.value, 'Pink');
assert.equal(Object.keys(pink).length, 8);

const buildScript = text('scripts/build-ipa.sh');
assert.match(buildScript, /\bxcodebuild\b/, 'IPA packaging must compile an actual native target');
assert.match(buildScript, /CODE_SIGNING_ALLOWED=NO/, 'The requested artifact must not require signing secrets');

// lipo's -verify_arch consumes following architecture names. Put the input
// executable first, otherwise its pathname is interpreted as an architecture.
assert.match(buildScript, /^\s*xcrun\s+lipo\s+"\$APP\/\$EXECUTABLE"\s+-verify_arch\s+arm64\s*$/m,
  'lipo must receive the app executable before -verify_arch arm64');

assert.match(buildScript, /ChatGPT-Remote-unsigned\.ipa/);
assert.match(buildScript, /SHA256SUMS\.txt/);

const workflow = text('.github/workflows/codex-remote-ipa.yml', repository);
assert.match(workflow, /workflow_dispatch:/);
assert.match(workflow, /runs-on:\s*xcode-27\b/);
assert.match(workflow, /timeout-minutes:\s*25\b/);
assert.match(workflow, /permissions:\s*\n\s+contents:\s*read\b/);
assert.match(workflow, /node --test codex-remote\/host\/test\/\*\.test\.mjs/);
assert.match(workflow, /bash codex-remote\/scripts\/build-ipa\.sh/);
assert.match(workflow, /swiftc -swift-version 5/);
assert.match(workflow, /codex-remote\/tests\/ios-model-smoke\.swift/);
assert.ok(!/\$\{\{[^}]*\bsecrets(?:\.|\[)|contents:\s*write|gh release|pull_request_target/.test(workflow), 'Unsigned build must not access signing secrets or publish releases');
for (const match of workflow.matchAll(/uses:\s*([^\s#]+)/g)) {
  assert.match(match[1], /^actions\/[a-z-]+@[a-f0-9]{40}$/, `Action must be pinned to its official source commit: ${match[1]}`);
}

console.log(`PASS: source/packaging contracts (${swiftFiles.length} Swift files, ${testFiles.length} host test files).`);
console.log('This check validates source structure and parser syntax; xcodebuild and real-device acceptance remain separate.');
