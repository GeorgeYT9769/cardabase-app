import 'package:barcode_widget/barcode_widget.dart';
import 'package:cardabase/util/barcode_type_extensions.dart';
import 'package:material_ui/material_ui.dart';

class BarcodeTypeSelectorDialog extends StatelessWidget {
  const BarcodeTypeSelectorDialog({
    super.key,
    this.allowedTypes,
  });

  final List<BarcodeType?>? allowedTypes;

  @override
  Widget build(BuildContext context) {
    final List<BarcodeType?> allowedTypes =
        this.allowedTypes ?? [null, ...BarcodeType.values];
    return AlertDialog(
      title: const Text('Barcode Type'),
      content: SizedBox(
        height: 300,
        width: double.maxFinite,
        child: Scrollbar(
          thumbVisibility: true,
          radius: Radius.circular(4.0),
          interactive: true,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: allowedTypes.length,
            itemBuilder: (context, index) {
              final type = allowedTypes[index];
              return ListTile(
                title: Text(type?.getLabel() ?? 'None'),
                onTap: () => Navigator.of(context).pop(SelectedBarcodeType(type)),
              );
            },
          ),
        ),
      ),
    );
  }
}

class SelectedBarcodeType {
  final BarcodeType? type;
  SelectedBarcodeType(this.type);
}
