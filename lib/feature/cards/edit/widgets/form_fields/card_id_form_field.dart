import 'package:cardabase/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

class CardIdFormField extends StatelessWidget {
  const CardIdFormField({
    super.key,
    required this.controller,
  });

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TextFormField(
      controller: controller,
      decoration: InputDecoration(
        labelText: 'Card ID',
        labelStyle: theme.emphasizedInputLabelStyle,
        prefixIcon: const Icon(Icons.perm_identity),
      ),
      keyboardType: TextInputType.text,
      style: theme.inputTextStyle,
    );
  }
}
