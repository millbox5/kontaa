import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Asset paths for the bundled unDraw illustrations (recoloured to the brand
/// blue). Keep these in sync with `assets/images/illustrations/`.
abstract final class Illustrations {
  static const String welcome = 'assets/images/illustrations/welcome.svg';
  static const String onboard = 'assets/images/illustrations/onboard.svg';
  static const String signin = 'assets/images/illustrations/signin.svg';
  static const String dashboard = 'assets/images/illustrations/dashboard.svg';
  static const String inventory = 'assets/images/illustrations/inventory.svg';
  static const String movements = 'assets/images/illustrations/movements.svg';
  static const String received = 'assets/images/illustrations/received.svg';
  static const String transfer = 'assets/images/illustrations/transfer.svg';
  static const String suppliers = 'assets/images/illustrations/suppliers.svg';
  static const String requisitions =
      'assets/images/illustrations/requisitions.svg';
  static const String reports = 'assets/images/illustrations/reports.svg';
  static const String analytics = 'assets/images/illustrations/analytics.svg';
  static const String organising = 'assets/images/illustrations/organising.svg';
  static const String categories = 'assets/images/illustrations/categories.svg';
  static const String shopping = 'assets/images/illustrations/shopping.svg';
  static const String search = 'assets/images/illustrations/search.svg';
  static const String offline = 'assets/images/illustrations/offline.svg';
  static const String error = 'assets/images/illustrations/error.svg';
  static const String empty = 'assets/images/illustrations/empty.svg';
  static const String dashboardBanner = 'assets/images/illustrations/g8822.png';
}

/// Renders a bundled SVG illustration at a fixed height, shrinking to fit
/// narrow screens.
class AppIllustration extends StatelessWidget {
  const AppIllustration(this.asset, {super.key, this.height = 180});

  final String asset;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: height, maxWidth: height * 1.6),
      child: SvgPicture.asset(
        asset,
        height: height,
        fit: BoxFit.contain,
        placeholderBuilder: (_) => SizedBox(height: height),
      ),
    );
  }
}
