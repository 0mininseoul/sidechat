import fcntl
import json
import os
import pathlib
import struct
import subprocess
import tempfile
import unittest

HOST = pathlib.Path(__file__).resolve().parents[1]
BUILD = HOST / '.build'
ORIGIN = 'chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/'
SECOND_ORIGIN = 'chrome-extension://cccccccccccccccccccccccccccccccc/'


def frame(value):
    data = value if isinstance(value, bytes) else json.dumps(value).encode()
    return struct.pack('<I', len(data)) + data


def decode_frames(raw):
    result = []
    while raw:
        if len(raw) < 4:
            raise AssertionError('unframed stdout')
        size = struct.unpack('<I', raw[:4])[0]
        if not 0 < size <= 65536 or len(raw) < size + 4:
            raise AssertionError('invalid output frame')
        result.append(json.loads(raw[4:4 + size]))
        raw = raw[4 + size:]
    return result


class HostTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        BUILD.mkdir(exist_ok=True)
        (BUILD / 'TestOrigin.swift').write_text('let allowedExtensionOrigins = ' + json.dumps([ORIGIN, SECOND_ORIGIN]) + '\nlet hostVersion = "9.8.7"\nlet usageEndpoint = ""\n')
        cls.binary = BUILD / 'test-host'
        sources = sorted((HOST / 'Sources').glob('*.swift'))
        command = ['swiftc', '-D', 'SIDECHAT_SYNTHETIC', '-module-cache-path', str(BUILD / 'module-cache'), '-o', str(cls.binary)]
        command += [str(path) for path in sources] + [str(BUILD / 'TestOrigin.swift')]
        result = subprocess.run(command, capture_output=True, text=True)
        if result.returncode:
            raise AssertionError('host cannot compile yet: ' + result.stderr)

    def run_host(self, raw, origin=ORIGIN):
        result = subprocess.run([str(self.binary), origin], input=raw, capture_output=True, timeout=8)
        self.assertEqual(result.stderr, b'')
        return decode_frames(result.stdout), result.returncode

    def request(self, **overrides):
        value = {'version': 1, 'id': 'test-1', 'command': 'hello'}
        value.update(overrides)
        return value

    def test_hello(self):
        messages, code = self.run_host(frame(self.request()))
        self.assertEqual(code, 0)
        self.assertEqual(messages, [{'version': 1, 'id': 'test-1', 'ok': True, 'data': {
            'readOnly': False, 'capabilities': ['hello', 'getMockChats', 'getVisibleChats', 'getChatPage', 'getLinkPreview', 'openRoom', 'getRoomMessages', 'closeRoom', 'getRoomImage', 'getRoomDate', 'getRoomReply', 'showInKakao', 'sendMessage', 'stagePhoto', 'sendPhotos', 'openCaptureSettings', 'getWallpaper', 'claimHost', 'openAccessibilitySettings', 'getDiagnostics', 'setUsage', 'setChatTab', 'getChatLists'],
            'hostVersion': '9.8.7', 'minExtensionVersion': '0.1.13'}}])

    def test_diagnostics_carry_only_versions_states_and_counts(self):
        messages, _ = self.run_host(frame(self.request(command='getDiagnostics')))
        data = messages[0]['data']
        self.assertEqual(set(data), {'hostVersion', 'macOS', 'kakaoVersion', 'kakaoPane', 'kakaoLists', 'listShape', 'trusted', 'captureAllowed', 'publicWindows', 'serverWindows'})
        self.assertEqual((data['hostVersion'], data['kakaoVersion'], data['kakaoPane'], data['kakaoLists'], data['listShape'], data['trusted'], data['captureAllowed'], data['publicWindows'], data['serverWindows']), ('9.8.7', None, None, None, None, False, False, 0, 0))
        self.assertRegex(data['macOS'], r'^\d+\.\d+\.\d+$')

    def test_accessibility_request_stays_out_of_the_system_in_tests(self):
        messages, _ = self.run_host(frame(self.request(command='openAccessibilitySettings')))
        self.assertEqual(messages, [{'version': 1, 'id': 'test-1', 'ok': True, 'data': {'opened': True}}])

    def test_capture_settings_open_without_touching_the_system_in_tests(self):
        messages, _ = self.run_host(frame(self.request(command='openCaptureSettings')))
        self.assertEqual(messages, [{'version': 1, 'id': 'test-1', 'ok': True, 'data': {'opened': True}}])

    def test_link_preview_refuses_loopback(self):
        messages, _ = self.run_host(frame(self.request(command='getLinkPreview', params={'url': 'http://127.0.0.1/'})))
        self.assertEqual(messages[0]['error']['code'], 'LINK_BLOCKED')

    def test_mock(self):
        messages, _ = self.run_host(frame(self.request(command='getMockChats')))
        data = messages[0]['data']
        self.assertEqual(data['source'], 'mock')
        self.assertEqual([c['id'] for c in data['chats']], ['mock-1', 'mock-2', 'mock-3'])
        self.assertTrue(data['partial'])
        for chat in data['chats']:
            self.assertEqual(set(chat), {'id', 'title', 'preview', 'time', 'unreadCount', 'isSelf'})

    def test_origin_denied_before_request_processing(self):
        messages, code = self.run_host(frame(self.request()), 'chrome-extension://bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb/')
        self.assertNotEqual(code, 0)
        self.assertEqual(messages[0]['error']['code'], 'ORIGIN_DENIED')
        self.assertIsNone(messages[0]['id'])

    def test_missing_and_extra_origin_arguments(self):
        for arguments in [[], [ORIGIN, 'extra'], [ORIGIN + '\n']]:
            with self.subTest(arguments=arguments):
                result = subprocess.run([str(self.binary)] + arguments, input=frame(self.request()), capture_output=True, timeout=5)
                self.assertEqual(result.stderr, b'')
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(decode_frames(result.stdout)[0]['error']['code'], 'ORIGIN_DENIED')

    def test_exact_frame_size_boundary(self):
        payload = json.dumps(self.request()).encode()
        payload += b' ' * (65536 - len(payload))
        messages, code = self.run_host(frame(payload))
        self.assertEqual(code, 0)
        self.assertTrue(messages[0]['ok'])

    def test_a_host_that_cannot_get_the_lock_leaves_kakaotalk_alone(self):
        commands = ['hello', 'getVisibleChats', 'claimHost', 'getWallpaper', 'openCaptureSettings', 'getMockChats']
        raw = b''.join(frame(self.request(id=f'test-{index}', command=command)) for index, command in enumerate(commands))
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, 'nested', 'host.lock')
            env = {**os.environ, 'SIDECHAT_TEST_LOCK': path}
            os.mkdir(os.path.dirname(path))
            with open(path, 'w') as holder:
                fcntl.flock(holder, fcntl.LOCK_EX)
                result = subprocess.run([str(self.binary), ORIGIN], input=raw, capture_output=True, timeout=8, env=env)
                messages = decode_frames(result.stdout)
                self.assertEqual(result.returncode, 0)
                self.assertEqual([m.get('error', {}).get('code') == 'HOST_BUSY' for m in messages], [False, True, True, False, False, False])
                self.assertTrue(all(messages[index]['ok'] for index in (0, 4, 5)))
            result = subprocess.run([str(self.binary), ORIGIN], input=frame(self.request(command='claimHost')), capture_output=True, timeout=8, env=env)
            self.assertEqual(decode_frames(result.stdout)[0]['data'], {'claimed': True})

    def test_the_lock_folder_is_made_when_missing(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, 'made', 'here', 'host.lock')
            result = subprocess.run([str(self.binary), ORIGIN], input=frame(self.request(command='claimHost')), capture_output=True, timeout=8, env={**os.environ, 'SIDECHAT_TEST_LOCK': path})
            self.assertEqual(decode_frames(result.stdout)[0]['data'], {'claimed': True})
            self.assertTrue(os.path.exists(path))

    def usage_run(self, folder, *requests):
        raw = b''.join(frame(self.request(id=f'test-{index}', **r)) for index, r in enumerate(requests))
        env = {**os.environ, 'SIDECHAT_TEST_USAGE_DIR': folder, 'SIDECHAT_TEST_LOCK': os.path.join(folder, 'host.lock')}
        result = subprocess.run([str(self.binary), ORIGIN], input=raw, capture_output=True, timeout=8, env=env)
        self.assertEqual(result.stderr, b'')
        return decode_frames(result.stdout)

    def test_usage_is_off_until_consent_and_counts_only_after_it(self):
        with tempfile.TemporaryDirectory() as folder:
            messages = self.usage_run(folder, {'command': 'setUsage', 'params': {}}, {'command': 'claimHost'})
            self.assertEqual(messages[0]['data'], {'consent': None, 'installId': None})
            self.assertFalse(os.path.exists(os.path.join(folder, 'usage.json')))
            messages = self.usage_run(folder, {'command': 'setUsage', 'params': {'consent': True, 'theme': 'terminal'}}, {'command': 'claimHost'})
            self.assertTrue(messages[0]['data']['consent'])
            self.assertRegex(messages[0]['data']['installId'], r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
            state = json.loads(pathlib.Path(folder, 'usage.json').read_text())
            [day] = state['days'].values()
            self.assertEqual((day['panelOpens'], day['roomOpens'], day['messagesSent'], day['theme']), (1, 0, 0, 'terminal'))
            self.assertEqual(set(state), {'consent', 'installId', 'days'})
            messages = self.usage_run(folder, {'command': 'setUsage', 'params': {'consent': False}})
            self.assertEqual(messages[0]['data']['consent'], False)
            self.assertEqual(json.loads(pathlib.Path(folder, 'usage.json').read_text())['days'], {})

    def test_usage_settings_are_checked(self):
        with tempfile.TemporaryDirectory() as folder:
            bad = [{'command': 'setUsage'}, {'command': 'setUsage', 'params': {'consent': 1}},
                   {'command': 'setUsage', 'params': {'theme': 'dark'}}, {'command': 'setUsage', 'params': {'title': 'x'}}]
            messages = self.usage_run(folder, *bad)
            self.assertEqual([m['error']['code'] for m in messages], ['REQUEST_INVALID'] * 4)

    def test_tab_switch_names_a_list_and_never_touches_kakaotalk_in_tests(self):
        with tempfile.TemporaryDirectory() as folder:
            bad = [{'command': 'setChatTab'}, {'command': 'setChatTab', 'params': {}}, {'command': 'setChatTab', 'params': {'tab': 'friends'}},
                   {'command': 'setChatTab', 'params': {'tab': 'chats', 'extra': 1}}]
            good = [{'command': 'setChatTab', 'params': {'tab': 'openChats'}}, {'command': 'setChatTab', 'params': {'tab': None}}]
            messages = self.usage_run(folder, *bad, *good)
            self.assertEqual([m['error']['code'] for m in messages[:4]], ['REQUEST_INVALID'] * 4)
            # The test build never looks up KakaoTalk; letting go of a list never picked has nothing to put back.
            self.assertEqual(messages[4]['error']['code'], 'KAKAO_NOT_RUNNING')
            self.assertEqual(messages[5]['error']['code'], 'KAKAO_NOT_RUNNING')

    def test_list_shape_takes_no_params_and_never_touches_kakaotalk_in_tests(self):
        with tempfile.TemporaryDirectory() as folder:
            messages = self.usage_run(folder, {'command': 'getChatLists', 'params': {}}, {'command': 'getChatLists'})
            self.assertEqual(messages[0]['error']['code'], 'REQUEST_INVALID')
            self.assertEqual(messages[1]['error']['code'], 'KAKAO_NOT_RUNNING')

    def test_every_listed_origin_is_allowed(self):
        messages, code = self.run_host(frame(self.request()), SECOND_ORIGIN)
        self.assertEqual(code, 0)
        self.assertTrue(messages[0]['ok'])

    def test_origin_requires_exact_trailing_slash(self):
        messages, _ = self.run_host(frame(self.request()), ORIGIN[:-1])
        self.assertEqual(messages[0]['error']['code'], 'ORIGIN_DENIED')

    def test_empty_input_is_clean_exit(self):
        self.assertEqual(self.run_host(b''), ([], 0))

    def test_partial_header(self):
        messages, _ = self.run_host(b'\x20\x00')
        self.assertEqual(messages[0]['error']['code'], 'FRAME_INVALID')

    def test_partial_payload(self):
        messages, _ = self.run_host(struct.pack('<I', 9) + b'{}')
        self.assertEqual(messages[0]['error']['code'], 'FRAME_INVALID')

    def test_oversized_frame(self):
        messages, _ = self.run_host(struct.pack('<I', 29360129))
        self.assertEqual(messages[0]['error']['code'], 'FRAME_TOO_LARGE')

    def test_large_frame_only_for_stagePhoto(self):
        payload = json.dumps(self.request()).encode()
        payload += b' ' * (65537 - len(payload))
        messages, _ = self.run_host(frame(payload))
        self.assertEqual(messages[0]['error']['code'], 'REQUEST_TOO_LARGE')

    def test_params_required_and_forbidden(self):
        room = {'chatId': 'visible-s-0', 'title': '합성', 'preview': None, 'time': None, 'titleRows': None}
        unnumbered = {key: value for key, value in room.items() if key != 'titleRows'}
        cases = [(self.request(command='openRoom'), 'REQUEST_INVALID'),
                 (self.request(command='openRoom', params=unnumbered), 'REQUEST_INVALID'),
                 (self.request(command='openRoom', params=dict(room, titleRows=0)), 'REQUEST_INVALID'),
                 (self.request(command='openRoom', params=dict(room, extra=1)), 'REQUEST_INVALID'),
                 (self.request(command='getRoomMessages', params={'roomToken': 'abcDEF0123456789', 'position': 'top'}), 'REQUEST_INVALID'),
                 (self.request(command='getLinkPreview', params={'url': 'file:///etc/hosts'}), 'REQUEST_INVALID'),
                 (self.request(command='openCaptureSettings', params={}), 'REQUEST_INVALID'),
                 (self.request(command='getChatPage'), 'REQUEST_INVALID'),
                 (self.request(command='getChatPage', params={'offset': -1, 'limit': 20}), 'REQUEST_INVALID'),
                 (self.request(command='getChatPage', params={'offset': 0, 'limit': 21}), 'REQUEST_INVALID'),
                 (self.request(command='getChatPage', params={'offset': 1.5, 'limit': 20}), 'REQUEST_INVALID'),
                 (self.request(command='getChatPage', params={'offset': True, 'limit': 20}), 'REQUEST_INVALID'),
                 (self.request(command='getChatPage', params={'offset': 0, 'limit': 16}), 'KAKAO_NOT_RUNNING'),
                 (self.request(command='openRoom', params=room), 'KAKAO_NOT_RUNNING')]
        for value, code in cases:
            with self.subTest(value=value):
                messages, _ = self.run_host(frame(value))
                self.assertEqual(messages[0]['error']['code'], code)

    def test_empty_frame(self):
        messages, _ = self.run_host(struct.pack('<I', 0))
        self.assertEqual(messages[0]['error']['code'], 'FRAME_INVALID')

    def test_malformed_json_never_echoes_content(self):
        messages, _ = self.run_host(frame(b'{secret-private-text'))
        self.assertEqual(messages[0]['error']['code'], 'JSON_INVALID')
        self.assertNotIn('secret-private-text', json.dumps(messages))
        self.assertIsNone(messages[0]['id'])

    def test_invalid_utf8(self):
        messages, _ = self.run_host(frame(b'\xff'))
        self.assertEqual(messages[0]['error']['code'], 'JSON_INVALID')

    def test_duplicate_keys_rejected(self):
        messages, _ = self.run_host(frame(b'{"version":1,"id":"first","id":"second","command":"hello"}'))
        self.assertEqual(messages[0]['error']['code'], 'JSON_INVALID')
        self.assertIsNone(messages[0]['id'])

    def test_escaped_duplicate_keys_rejected(self):
        payload = b'{"version":1,"id":"first","\\u0069d":"second","command":"hello"}'
        messages, _ = self.run_host(frame(payload))
        self.assertEqual(messages[0]['error']['code'], 'JSON_INVALID')
        self.assertIsNone(messages[0]['id'])

    def test_unknown_and_missing_keys(self):
        invalid = [self.request(script='danger'), {'version': 1, 'id': 'test-1'}, [], 1,
                   {'version': 1, 'id': 'test-1', 'command': 'hello', 'params': {}}]
        for value in invalid:
            with self.subTest(value=value):
                messages, _ = self.run_host(frame(value))
                self.assertEqual(messages[0]['error']['code'], 'REQUEST_INVALID')

    def test_ids_rejected_without_echo(self):
        for value in ['', 'x' * 65, 'bad\nsecret', 'test-1\n', 'test-1\r', 'é', 'space id', 1, None, True]:
            with self.subTest(value=value):
                messages, _ = self.run_host(frame(self.request(id=value)))
                self.assertEqual(messages[0]['error']['code'], 'REQUEST_INVALID')
                self.assertIsNone(messages[0]['id'])

    def test_version_exact(self):
        for value in [0, 2, '1', True, None, 1.0]:
            with self.subTest(value=value):
                messages, _ = self.run_host(frame(self.request(version=value)))
                self.assertEqual(messages[0]['error']['code'], 'VERSION_UNSUPPORTED')

    def test_commands_allowlist(self):
        for value in ['open', 'deleteMessage', 'getChats', '', 1, None]:
            with self.subTest(value=value):
                messages, _ = self.run_host(frame(self.request(command=value)))
                self.assertEqual(messages[0]['error']['code'], 'COMMAND_UNSUPPORTED')
                if value not in ['', None]:
                    self.assertNotIn(str(value), messages[0]['error']['message'])

    def test_multiple_frames(self):
        messages, _ = self.run_host(frame(self.request(id='one')) + frame(self.request(id='two')))
        self.assertEqual([message['id'] for message in messages], ['one', 'two'])

    def test_request_limit(self):
        messages, code = self.run_host(frame(self.request()) * 601)
        self.assertNotEqual(code, 0)
        self.assertEqual(len(messages), 601)
        self.assertEqual(messages[-1]['error']['code'], 'REQUEST_LIMIT')

    def test_bad_json_followed_by_valid_request(self):
        messages, _ = self.run_host(frame(b'{invalid') + frame(self.request()))
        self.assertEqual(messages[0]['error']['code'], 'JSON_INVALID')
        self.assertTrue(messages[1]['ok'])

    def test_incomplete_frame_times_out(self):
        process = subprocess.Popen([str(self.binary), ORIGIN], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        process.stdin.write(b'\x20')
        process.stdin.flush()
        process.wait(timeout=6)
        messages = decode_frames(process.stdout.read())
        self.assertEqual(messages[0]['error']['code'], 'FRAME_TIMEOUT')
        self.assertEqual(process.stderr.read(), b'')
        process.stdin.close()
        process.stdout.close()
        process.stderr.close()


if __name__ == '__main__':
    unittest.main()
