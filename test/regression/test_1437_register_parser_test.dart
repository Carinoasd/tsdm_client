// Captured server responses are concatenated verbatim, no whitespace between fragments.
// ignore_for_file: missing_whitespace_between_adjacent_strings

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/fp.dart';
import 'package:tsdm_client/features/authentication/repository/models/register_form.dart';
import 'package:tsdm_client/features/authentication/utils/register_parser.dart';

/// The sign up page of a Discuz! X5 forum with the default settings (a captcha, no invite, no rules).
String _page() => File('test/data/register_form.html').readAsStringSync();

/// [_page] with [rows] added after the email field.
String _withRows(String rows) {
  const anchor = '<span id="seccode_cSnCh6rd"></span>';
  final page = _page();
  expect(page, contains(anchor));
  return page.replaceFirst(anchor, '$rows$anchor');
}

String _row(String label, String control, {bool required = false, String tip = ''}) =>
    '<div class="rfm"><table><tr>'
    '<th>${required ? '<span class="rq">*</span>' : ''}<label>$label:</label></th>'
    '<td>$control</td>'
    '<td class="tipcol"><i class="p_tip">$tip</i></td>'
    '</tr></table></div>';

/// The forum's answer to a refused sign up, captured from the forum server (Discuz! X5).
const _wrongCaptcha =
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<root><![CDATA[抱歉，验证码填写错误<script type="text/javascript" reload="1">'
    "if(typeof errorhandle_register=='function') {errorhandle_register('抱歉，验证码填写错误', {});}</script>"
    '<script type="text/javascript" reload="1">'
    "if(typeof updateseccode != 'undefined') { updateseccode('cSnCh6rd'); }</script>]]></root>";

/// The answer to an accepted one, in the shape `dshowmessage()` prints (`function_message.php`).
const _succeed =
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<root><![CDATA[<script type="text/javascript" reload="1">'
    "if(\$('succeedmessage')) {\$('succeedmessage').innerHTML = '感谢您注册 Example，现在将以 新手上路 身份登录站点';}"
    "if(typeof succeedhandle_register=='function') {succeedhandle_register('https://example.com/./', "
    "'感谢您注册 Example，现在将以 新手上路 身份登录站点', "
    "{'bbname':'Example','username':'Alice','usergroup':'<font color=\\\"Red\\\">新手上路</font>','uid':'1000'});}"
    '</script>]]></root>';

/// The answer of the step that only sends the email with the sign up address (`sendregisterurl`).
const _emailSent =
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<root><![CDATA[<script type="text/javascript" reload="1">'
    "if(typeof succeedhandle_sendregister=='function') {succeedhandle_sendregister('https://example.com/./', "
    "'感谢您注册 Example，<br />系统给您发送了一封带有注册地址的邮件', {'bbname':'Example'});}"
    '</script>]]></root>';

void main() {
  group('sign up form', () {
    test('default page', () {
      final form = RegisterParser.parseForm(_page()).unwrap();
      expect(form.action, 'member.php?mod=register');
      expect(form.hidden, {
        'regsubmit': 'yes',
        'formhash': 'XXXXXXXX',
        'referer': 'https://example.com/./',
        'activationauth': '',
      });
      // The names are the ids: the page prints an empty name its script fills in.
      expect(form.fields.map((f) => f.name), ['o34Rtv', 'R3qf1l', 'jEYeT3', 'ayI94N']);
      expect(form.fields.map((f) => f.label), ['用户名', '密码', '确认密码', 'Email']);
      expect(form.fields.map((f) => f.kind), [
        RegisterFieldKind.text,
        RegisterFieldKind.password,
        RegisterFieldKind.password,
        RegisterFieldKind.text,
      ]);
      expect(form.fields.map((f) => f.required), [true, true, true, false]);
      expect(form.fields.first.maxLength, 15);
      expect(form.fields.first.hint, '用户名由 3 到 15 个字符组成');
      expect(form.secCodeHash, 'cSnCh6rd');
      expect(form.secCodeModule, 'member::register');
      expect(form.needCaptcha, isTrue);
      expect(form.needQuestion, isFalse);
      expect(form.rulesValue, isNull);
      expect(form.unsupported, isFalse);
    });

    test('invite code, manual check message and profile fields', () {
      final form = RegisterParser.parseForm(
        _withRows(
          _row('邀请码', '<input type="text" id="invitecode" name="invitecode" class="px" required />', required: true) +
              _row('注册原因', '<input id="regmessage" name="regmessage" class="px" required />', required: true) +
              _row(
                '性别',
                '<select name="gender" id="gender"><option value="0">保密</option>'
                    '<option value="1" selected="selected">男</option><option value="2">女</option></select>',
              ) +
              _row(
                '类型',
                '<label><input type="radio" name="field1" value="a" />甲</label>'
                    '<label><input type="radio" name="field1" value="b" checked="checked" />乙</label>',
              ) +
              _row('自我介绍', '<textarea name="bio" id="bio">hi</textarea>', tip: '随便写'),
        ),
      ).unwrap();
      final byName = {for (final f in form.fields) f.name: f};
      expect(byName['invitecode']!.required, isTrue);
      expect(byName['regmessage']!.label, '注册原因');
      expect(byName['gender']!.kind, RegisterFieldKind.select);
      expect(byName['gender']!.value, '1');
      expect(byName['gender']!.options, [
        (value: '0', label: '保密'),
        (value: '1', label: '男'),
        (value: '2', label: '女'),
      ]);
      expect(byName['field1']!.kind, RegisterFieldKind.select);
      expect(byName['field1']!.value, 'b');
      expect(byName['field1']!.options, [(value: 'a', label: '甲'), (value: 'b', label: '乙')]);
      expect(byName['bio']!.kind, RegisterFieldKind.textarea);
      expect(byName['bio']!.value, 'hi');
      expect(byName['bio']!.hint, '随便写');
      expect(form.unsupported, isFalse);
    });

    test('a control the app can not draw: skipped when optional, the browser when required', () {
      final optional = RegisterParser.parseForm(_withRows(_row('头像', '<input type="file" name="avatar" />'))).unwrap();
      expect(optional.unsupported, isFalse);
      expect(optional.fields.map((f) => f.name), isNot(contains('avatar')));

      final required = RegisterParser.parseForm(
        _withRows(_row('证件', '<input type="file" name="idcard" />', required: true)),
      ).unwrap();
      expect(required.unsupported, isTrue);

      final region = RegisterParser.parseForm(
        _withRows(
          _row(
            '居住地',
            '<select name="resideprovince" onchange="showdistrict(\'residedistrictbox\', 1)">'
                '<option value="">-省份-</option></select>',
            required: true,
          ),
        ),
      ).unwrap();
      expect(region.unsupported, isTrue);
    });

    test('rules and question', () {
      final page = _page()
          .replaceFirst(
            '<button class="pn pnc" id="registerformsubmit"',
            '<input type="checkbox" class="pc" name="agreebbrule" value="a1b2c3d4" id="agreebbrule" '
                'checked="checked" /><button class="pn pnc" id="registerformsubmit"',
          )
          .replaceFirst(
            RegExp('<div class="c" style="width:700px;height:350px;overflow:auto">.*?</div>', dotAll: true),
            '<div class="c" style="width:700px;height:350px;overflow:auto">第一条<br />第二条 &amp; 其他</div>',
          )
          .replaceFirst(
            '<span id="seccode_cSnCh6rd"></span>',
            '<span id="secqaa_qSAbCd12"></span><script type="text/javascript" reload="1">'
                "updatesecqaa('qSAbCd12', '<sec>', 'member::register');</script>"
                '<span id="seccode_cSnCh6rd"></span>',
          );
      final form = RegisterParser.parseForm(page).unwrap();
      expect(form.rulesValue, 'a1b2c3d4');
      expect(form.rulesText, '第一条\n第二条 & 其他');
      expect(form.secQaaHash, 'qSAbCd12');
      expect(form.secCodeHash, 'cSnCh6rd');
      // The checkbox is not a field to fill.
      expect(form.fields.map((f) => f.name), isNot(contains('agreebbrule')));
    });

    test('the email step: the form names its own handler', () {
      final page = _page().replaceFirst(
        '<input type="hidden" name="activationauth" value="" />',
        '<input type="hidden" name="activationauth" value="" /><input type="hidden" name="handlekey" '
            'value="sendregister"/>',
      );
      expect(RegisterParser.parseForm(page).unwrap().hidden['handlekey'], 'sendregister');
    });

    test('sign up closed: the message of the forum', () {
      const page =
          '<html><body><div id="messagetext" class="alert_error"><p>抱歉，目前站点禁止新用户注册</p>'
          '<script type="text/javascript">history.back();</script></div></body></html>';
      final e = RegisterParser.parseForm(page).unwrapErr();
      expect(e, isA<RegisterUnavailableException>());
      expect(e.message, '抱歉，目前站点禁止新用户注册');
    });

    test('another page', () {
      expect(
        RegisterParser.parseForm('<html><body><p>hello</p></body></html>').unwrapErr(),
        isA<RegisterFormNotFoundException>(),
      );
    });
  });

  group('sign up answer', () {
    test('refused', () {
      final e = RegisterParser.parseResult(_wrongCaptcha).unwrapErr();
      expect(e, isA<RegisterRejectedException>());
      expect(e.message, '抱歉，验证码填写错误');
    });

    test('refused, a quote and a tag in the message', () {
      final e = RegisterParser.parseResult(
        "<root><![CDATA[<script>errorhandle_register('用户名 \\'A\\' 无效<br />请更换', {});</script>]]></root>",
      ).unwrapErr();
      expect(e.message, "用户名 'A' 无效\n请更换");
    });

    test('accepted and logged in', () {
      final result = RegisterParser.parseResult(_succeed).unwrap();
      expect(result, isA<RegisterLoggedIn>());
      result as RegisterLoggedIn;
      expect(result.user.uid, 1000);
      expect(result.user.username, 'Alice');
      expect(result.message, '感谢您注册 Example，现在将以 新手上路 身份登录站点');
    });

    test('accepted, no account yet', () {
      final result = RegisterParser.parseResult(_emailSent).unwrap();
      expect(result, isA<RegisterPending>());
      expect(result.message, '感谢您注册 Example，\n系统给您发送了一封带有注册地址的邮件');
    });

    test('neither', () {
      expect(
        RegisterParser.parseResult('<html><body>502 Bad Gateway</body></html>').unwrapErr(),
        isA<RegisterMessageNotFoundException>(),
      );
    });
  });

  test('question', () {
    expect(
      RegisterParser.parseQuestion('<?xml version="1.0" encoding="utf-8"?>\n<root><![CDATA[1 + 1 = ?]]></root>'),
      '1 + 1 = ?',
    );
    expect(RegisterParser.parseQuestion('<root><![CDATA[]]></root>'), '');
  });
}
