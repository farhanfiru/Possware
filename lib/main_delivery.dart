// Entry point for POSWare Delivery App
// Separated cleanly inside lib/delivery/
import 'delivery/delivery_app.dart' as delivery_app;

Future<void> main() async {
  await delivery_app.main();
}
