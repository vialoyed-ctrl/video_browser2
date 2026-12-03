import 'package:get/get.dart';

import '../../data/sources/video_source.dart';
import 'home_controller.dart';

class HomeBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut<HomeController>(
      () => HomeController(
        SourceRegistry.byId('site91') ?? Get.find<VideoSource>(),
      ),
      tag: 'site91',
      fenix: true,
    );
    Get.lazyPut<HomeController>(
      () => HomeController(
        SourceRegistry.byId('site91md') ?? Get.find<VideoSource>(),
      ),
      tag: 'site91md',
      fenix: true,
    );
    Get.lazyPut<HomeController>(
      () => Get.find<HomeController>(tag: 'site91'),
      fenix: true,
    );
  }
}
