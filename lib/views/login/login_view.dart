library login;

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:oasx/controller/settings.dart';
import 'package:oasx/model/const/storage_key.dart';
import 'package:oasx/service/locale_service.dart';
import 'package:oasx/service/script_service.dart';
import 'package:oasx/translation/i18n_content.dart';
import 'package:oasx/views/server/server_view.dart';
import 'package:styled_widget/styled_widget.dart';

import 'package:oasx/api/api_client.dart';
import 'package:oasx/views/layout/appbar.dart';
import 'package:oasx/utils/platform_utils.dart';

part './login_binding.dart';
part '../../controller/login/login_controller.dart';

class LoginView extends StatefulWidget {
  const LoginView({Key? key}) : super(key: key);

  @override
  State<LoginView> createState() => _LoginViewState();
}

class _LoginViewState extends State<LoginView> {
  final _formKey = GlobalKey<FormState>();
  late final LoginController _loginController;
  late final TextEditingController _addressController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;

  @override
  void initState() {
    super.initState();
    _loginController = Get.find<LoginController>();
    _addressController =
        TextEditingController(text: _loginController.address.value);
    _usernameController =
        TextEditingController(text: _loginController.username.value);
    _passwordController =
        TextEditingController(text: _loginController.password.value);
  }

  @override
  void dispose() {
    _addressController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: buildPlatformAppBar(context),
      floatingActionButton: PlatformUtils.isWindows ? _serverButton() : null,
      body: _login(context),
    );
  }

  Widget _login(BuildContext context) {
    final List<double> maxWidthHigh = switch (Theme.of(context).platform) {
      TargetPlatform.windows => [400, 500],
      TargetPlatform.linux => [400, 500],
      TargetPlatform.macOS => [400, 500],
      _ => [],
    };
    return Form(
      key: _formKey,
      child: <Widget>[
        _admin(context),
        _address(),
        _username(),
        _password(),
        _signin(),
      ].toColumn(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.center),
    )
        .padding(vertical: 10)
        .constrained(
            maxHeight: maxWidthHigh.isNotEmpty ? maxWidthHigh[0] : 500,
            maxWidth: maxWidthHigh.isNotEmpty ? maxWidthHigh[1] : 400)
        .alignment(Alignment.center);
  }

  Widget _admin(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Text(
      'Admin Login',
      textAlign: TextAlign.center,
      style: TextStyle(
          color: theme.colorScheme.primary,
          fontSize: 24,
          fontWeight: FontWeight.bold),
    ).padding(horizontal: 20);
  }

  Widget _username() {
    return TextFormField(
      controller: _usernameController,
      decoration: const InputDecoration(labelText: 'Username'),
    ).padding(horizontal: 20, top: 5);
  }

  Widget _password() {
    return TextFormField(
      controller: _passwordController,
      decoration: const InputDecoration(labelText: 'Password'),
      obscureText: true,
    ).padding(horizontal: 20, top: 20);
  }

  Widget _address() {
    return TextFormField(
      controller: _addressController,
      decoration: const InputDecoration(labelText: 'Address'),
    ).padding(horizontal: 20, top: 20);
  }

  Widget _signin() {
    return ElevatedButton(
      onPressed: () async {
        if (_formKey.currentState?.validate() ?? false) {
          await _loginController.toMain(data: {
            'address': _addressController.text,
            'username': _usernameController.text,
            'password': _passwordController.text,
          });
        }
      },
      child: const Text('Login'),
    ).padding(horizontal: 20, top: 40);
  }

  Widget _serverButton() {
    return FloatingActionButton(
        heroTag: 'SERVER',
        child: const Icon(Icons.developer_board_rounded),
        onPressed: () {
          Get.toNamed('/server');
        });
  }
}
