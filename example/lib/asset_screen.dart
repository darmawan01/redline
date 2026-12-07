import 'package:flutter/material.dart';

/// App-local paths and family names, also used unchanged from the companion.
class AssetScreen extends StatelessWidget {
  const AssetScreen({super.key});

  @override
  Widget build(BuildContext context) => const Material(
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Image(image: AssetImage('assets/images/redline.png'), width: 80, height: 80),
      Text('App assets and Abel', style: TextStyle(fontFamily: 'Abel', fontSize: 28)),
    ]),
  );
}
