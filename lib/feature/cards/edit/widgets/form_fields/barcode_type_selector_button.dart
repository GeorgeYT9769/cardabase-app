import 'package:barcode_widget/barcode_widget.dart';
import 'package:cardabase/theme/theme.dart';
import 'package:cardabase/util/barcode_type_extensions.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bounceable/flutter_bounceable.dart';

class BarcodeTypeSelectorButton extends StatelessWidget {
  const BarcodeTypeSelectorButton({
    super.key,
    required this.barcodeType,
    required this.onPressed,
  });

  final BarcodeType? barcodeType;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isSquareCode = barcodeType == BarcodeType.QrCode ||
        barcodeType == BarcodeType.DataMatrix ||
        barcodeType == BarcodeType.Aztec;

    return Bounceable(
      onTap: () {},
      child: SizedBox(
        height: 60,
        child: OutlinedButton(
          style: theme.tileButtonStyle(),
          onPressed: onPressed,
          child: Row(
            children: [
              Icon(
                barcodeType == null
                    ? Icons.not_interested
                    : (isSquareCode ? Icons.qr_code_2 : CupertinoIcons.barcode),
                color: theme.colorScheme.secondary,
              ),
              const SizedBox(width: 15),
              Text(
                'Barcode Type',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.inverseSurface,
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                ),
              ),
              const Spacer(),
              Text(
                barcodeType?.getLabel() ?? 'None',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.tertiary,
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              const SizedBox(width: 5),
              Icon(
                Icons.arrow_drop_down,
                color: theme.colorScheme.secondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
