
import '../models/route.dart';
import 'route_database.dart';


class RouteLoader {
  RouteLoader._();

  
  static Future<List<JeepneyRoute>> load() async {
    return RouteDatabase.loadRoutes();
  }
}