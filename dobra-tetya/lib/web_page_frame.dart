import 'package:flutter/material.dart';

/// The platform view stays mounted when an error is shown or dismissed.
class WebPageFrame extends StatelessWidget {
  const WebPageFrame(
      {super.key, required this.content, this.loading, this.error});
  final Widget content;
  final Widget? loading, error;
  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        content,
        if (loading != null) Positioned.fill(child: loading!),
        if (error != null) Positioned.fill(child: error!),
      ]);
}
