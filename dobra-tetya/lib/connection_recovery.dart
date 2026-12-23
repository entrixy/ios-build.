import 'package:flutter/material.dart';

class ConnectionRecovery extends StatelessWidget {
  const ConnectionRecovery(
      {super.key, required this.version, this.compact = false});
  final String version;
  final bool compact;

  Widget _spinner(double size) => SizedBox(
      width: size,
      height: size,
      child: const CircularProgressIndicator(
          strokeWidth: 3,
          color: Color(0xFFF18E90),
          backgroundColor: Color(0xFFF2D8D5)));

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return IgnorePointer(
          child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Material(
                      color: const Color(0xFFFBE6E3),
                      borderRadius: BorderRadius.circular(20),
                      child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            _spinner(18),
                            const SizedBox(width: 12),
                            const Flexible(
                                child: Text(
                                    'Связь с сервером потерялась. Уже ищем…',
                                    style: TextStyle(
                                        fontSize: 13,
                                        color: Color(0xFF555555)))),
                          ]))))));
    }
    return Material(
        color: const Color(0xFFFBE6E3),
        child: Stack(children: [
          Center(
              child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    SizedBox(
                        width: 108,
                        height: 108,
                        child: Stack(alignment: Alignment.center, children: [
                          _spinner(108),
                          Image.asset('assets/car-only.png',
                              width: 68, height: 68, fit: BoxFit.contain),
                        ])),
                    const SizedBox(height: 28),
                    const Text('Связь с сервером потерялась.\nУже ищем…',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 16,
                            height: 1.4,
                            color: Color(0xFF555555))),
                  ]))),
          Positioned(
              bottom: 8,
              left: 0,
              right: 0,
              child: Text('Версия $version',
                  textAlign: TextAlign.center,
                  style:
                      const TextStyle(fontSize: 12, color: Color(0xFF888888)))),
        ]));
  }
}
