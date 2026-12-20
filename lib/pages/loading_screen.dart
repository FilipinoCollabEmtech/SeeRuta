import 'package:material_ui/material_ui.dart';






class LoadingScreen extends StatelessWidget {
  const LoadingScreen({super.key});

  
  static const String iconAsset = 'assets/icon/ruta-icon.png';

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.white,
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.all(Radius.circular(36)),
          child: Image(
            image: AssetImage(iconAsset),
            width: 160,
            height: 160,
            fit: BoxFit.cover,
          ),
        ),
      ),
    );
  }
}
