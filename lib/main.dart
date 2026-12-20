import 'dart:async' show unawaited;
import 'dart:math' show pi, sin;

import 'package:material_ui/material_ui.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show MapLibreMap;

import 'models/route.dart';
import 'pages/admin_page.dart';
import 'pages/barangay_route_page.dart';
import 'pages/code_scan_page.dart';
import 'pages/home_page.dart';
import 'pages/loading_screen.dart';
import 'pages/offline_map_assets.dart';
import 'pages/profile_page.dart';
import 'pages/researcher_page.dart';
import 'services/map_motion.dart';
import 'services/route_focus.dart';
import 'services/route_loader.dart';
import 'services/route_planner.dart';
import 'widgets/grave_particles.dart';
import 'widgets/konami.dart';
import 'widgets/pill_nav_bar.dart';

const String kAppVersion = '1.0.0';

void main() {
  
  
  unawaited(MapLibreMap.preWarm());
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SeeRuta',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      // The MapLibre, camera and map plugins still build with the legacy
      // in-framework Material library, so give them theme and localization
      // data until they migrate to material_ui.
      // ignore: deprecated_member_use
      builder: (context, child) => MaterialUiCompatibilityBridge(
        child: child ?? const SizedBox.shrink(),
      ),
      home: const StartupScreen(),
    );
  }
}







class StartupScreen extends StatefulWidget {
  const StartupScreen({super.key});

  @override
  State<StartupScreen> createState() => _StartupScreenState();
}

class _StartupScreenState extends State<StartupScreen>
    with SingleTickerProviderStateMixin {
  
  
  
  static const Duration _minimumSplash = Duration(seconds: 3);

  
  static const Duration _splashFadeDuration = Duration(milliseconds: 350);

  RouteState? _routes;
  
  bool _splashDone = false;
  
  bool _splashRemoved = false;

  
  
  
  
  late final AnimationController _splashFade = AnimationController(
    vsync: this,
    duration: _splashFadeDuration,
    value: 1,
  );

  @override
  void initState() {
    super.initState();
    _splashFade.addStatusListener(_onSplashFadeStatus);
    _start();
  }

  @override
  void dispose() {
    _splashFade.removeStatusListener(_onSplashFadeStatus);
    _splashFade.dispose();
    super.dispose();
  }

  void _onSplashFadeStatus(AnimationStatus status) {
    if (status != AnimationStatus.dismissed || !mounted) return;
    setState(() => _splashRemoved = true);
  }

  Future<void> _start() async {
    
    await WidgetsBinding.instance.endOfFrame;
    final minimumSplash = Future<void>.delayed(_minimumSplash);
    
    
    
    final routesFuture = RouteLoader.load();
    final mapFuture = _prepareMapAssets();

    List<JeepneyRoute> routes;
    try {
      routes = await routesFuture;
    } catch (error) {
      
      debugPrint('Route catalogue failed to load: $error');
      routes = const [];
    }
    if (!mounted) return;
    
    
    setState(() => _routes = RouteState(RoutePlanner(routes)));

    await mapFuture;
    await minimumSplash;
    if (!mounted) return;
    
    setState(() => _splashDone = true);
    
    
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    _splashFade.reverse(from: 1);
  }

  
  
  Future<void> _prepareMapAssets() async {
    try {
      await OfflineMapAssets.prepare();
    } catch (error) {
      
      debugPrint('Offline map preparation failed at startup: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final routes = _routes;
    if (routes == null) return const LoadingScreen();
    
    
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          ignoring: !_splashDone,
          child: HomeScreen(routes: routes),
        ),
        if (!_splashRemoved)
          
          
          IgnorePointer(
            ignoring: _splashDone,
            child: AbsorbPointer(
              child: FadeTransition(
                opacity: _splashFade,
                child: const LoadingScreen(),
              ),
            ),
          ),
      ],
    );
  }
}




class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.routes});

  
  final RouteState routes;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with TickerProviderStateMixin {
  
  
  
  static const int _homePage = 0;
  static const int _cameraDemoPage = 1;
  static const int _profileSlot = 2;
  static const int _barangayPage = 3;

  int _destIndex = _homePage;
  bool _adminUnlocked = false;
  
  final ValueNotifier<bool> _showZoomInfo = ValueNotifier<bool>(false);
  
  final ValueNotifier<Map<String, String>> _debugStats =
      ValueNotifier<Map<String, String>>({});
  
  final ValueNotifier<int> _rebuildStyleKey = ValueNotifier<int>(0);
  
  final ValueNotifier<int> _locateRequests = ValueNotifier<int>(0);

  final ValueNotifier<bool> _homeActive = ValueNotifier<bool>(true);

  
  final ValueNotifier<bool> _showVectorTiles = ValueNotifier<bool>(true);
  final ValueNotifier<bool> _showCebuBoundary = ValueNotifier<bool>(true);
  final ValueNotifier<bool> _showCebuArrow = ValueNotifier<bool>(true);
  final ValueNotifier<bool> _showUserLocation = ValueNotifier<bool>(true);
  final ValueNotifier<bool> _showRoutePolyline = ValueNotifier<bool>(true);
  final ValueNotifier<bool> _showBarangayPolygons = ValueNotifier<bool>(true);
  final ValueNotifier<bool> _showBarangayLabels = ValueNotifier<bool>(true);
  final ValueNotifier<bool> _showZoomReadout = ValueNotifier<bool>(false);

  /// Admin > Map motion (debug): snappy rendering switches for the Home map.
  final MapMotionSettings _mapMotion = MapMotionSettings();

  bool _shaking = false;
  bool _rising = false;
  bool _revealing = false;

  
  
  late final AnimationController _slideController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: 1,
  );
  
  int _currentPage = _homePage;
  
  int? _leavingPage;
  
  
  bool _forward = true;
  
  
  
  
  final Set<int> _builtPages = {_homePage};

  
  
  
  
  final Map<int, Widget> _pageWidgets = {};

  
  
  
  static const List<int> _tabOrder = [
    _homePage,
    _barangayPage,
    _cameraDemoPage,
    _profileSlot,
  ];

  static int _orderOf(int page) => _tabOrder.indexOf(page);

  late final KonamiController _konami = KonamiController();
  late final AnimationController _shakeController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );

  @override
  void initState() {
    super.initState();
    _konami.addListener(_onKonami);
    RouteFocus.tabRequest.addListener(_onTabRequest);
  }

  
  void _onTabRequest() {
    final page = RouteFocus.tabRequest.value;
    if (page == null || !mounted) return;
    RouteFocus.tabRequest.value = null;
    _goTo(page);
  }

  @override
  void dispose() {
    _konami.removeListener(_onKonami);
    RouteFocus.tabRequest.removeListener(_onTabRequest);
    _konami.dispose();
    _shakeController.dispose();
    _slideController.dispose();
    _showZoomInfo.dispose();
    _debugStats.dispose();
    _showVectorTiles.dispose();
    _showCebuBoundary.dispose();
    _showCebuArrow.dispose();
    _showUserLocation.dispose();
    _showRoutePolyline.dispose();
    _showBarangayPolygons.dispose();
    _showBarangayLabels.dispose();
    _showZoomReadout.dispose();
    _mapMotion.dispose();
    _rebuildStyleKey.dispose();
    _locateRequests.dispose();
    _homeActive.dispose();
    super.dispose();
  }

  void _onKonami() {
    if (_konami.completed) _startReveal();
  }

  
  
  
  
  void _goTo(int page) {
    
    
    if (!_adminUnlocked && page != _destIndex) {
      _konami.add(page == _homePage ? 'b' : 'a');
    }
    if (page == _destIndex) return;
    _slideTo(page);
  }

  
  
  
  
  
  Future<void> _slideTo(
    int page, {
    Duration duration = const Duration(milliseconds: 300),
    Curve curve = Curves.easeInOut,
  }) async {
    if (page == _destIndex && _leavingPage == null) return;
    
    
    if (_leavingPage != null) {
      _slideController.stop();
      _currentPage = _destIndex;
      _leavingPage = null;
    }
    final from = _currentPage;
    if (page == from) return;
    _builtPages.add(page);
    setState(() {
      _leavingPage = from;
      _destIndex = page;
      _forward = _orderOf(page) > _orderOf(from);
    });
    _slideController.duration = duration;
    await _slideController.forward(from: 0);
    if (!mounted) return;
    setState(() {
      _currentPage = page;
      _leavingPage = null;
      _homeActive.value = page == _homePage;
      
      
      
      _builtPages.removeWhere((p) {
        if (p == _homePage || p == page) return false;
        _pageWidgets.remove(p);
        return true;
      });
    });
  }

  
  
  Future<void> _startReveal() async {
    if (_revealing || _adminUnlocked) return;
    _revealing = true;
    _konami.reset();
    try {
      
      setState(() => _shaking = true);
      await _shakeController.forward(from: 0);
      setState(() => _shaking = false);
      await Future.delayed(const Duration(milliseconds: 200));
      
      setState(() => _rising = true);
      await _slideTo(
        _profileSlot,
        duration: const Duration(milliseconds: 1400),
        curve: const ZombieLurch(),
      );
      
      
      
      _pageWidgets.remove(_profileSlot);
      setState(() {
        _rising = false;
        _adminUnlocked = true;
        _destIndex = _profileSlot;
      });
    } catch (e) {
      debugPrint('Reveal failed: $e');
      setState(() {
        _shaking = false;
        _rising = false;
      });
    }
    _revealing = false;
  }

  void _drawerExample(BuildContext context, String label) {
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$label — example only')),
    );
  }

  
  Widget _aboveBar(Widget page) => Builder(
        builder: (context) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
          child: page,
        ),
      );

  
  
  Widget _pageAt(int index) =>
      _pageWidgets.putIfAbsent(index, () => _buildPage(index));

  Widget _buildPage(int index) {
    switch (index) {
      case _homePage:
        return HomePage(
          showZoomInfo: _showZoomInfo,
          debugStats: _debugStats,
          showVectorTiles: _showVectorTiles,
          showCebuBoundary: _showCebuBoundary,
          showCebuArrow: _showCebuArrow,
          showUserLocation: _showUserLocation,
          showZoomReadout: _showZoomReadout,
          mapMotion: _mapMotion,
          rebuildStyleKey: _rebuildStyleKey,
          locateRequest: _locateRequests,
          routes: widget.routes,
          homeActive: _homeActive,
        );
      case _cameraDemoPage:
        return _aboveBar(const CodeScanPage());
      case _barangayPage:
        return _aboveBar(
          BarangayRoutePage(
            showBarangayPolygons: _showBarangayPolygons,
            showBarangayLabels: _showBarangayLabels,
            showRoutePolyline: _showRoutePolyline,
          ),
        );
      default:
        return _aboveBar(
          _adminUnlocked
              ? AdminPage(
                  showZoomInfo: _showZoomInfo,
                  debugStats: _debugStats,
                  showVectorTiles: _showVectorTiles,
                  showCebuBoundary: _showCebuBoundary,
                  showCebuArrow: _showCebuArrow,
                  showUserLocation: _showUserLocation,
                  showRoutePolyline: _showRoutePolyline,
                  showBarangayPolygons: _showBarangayPolygons,
                  showBarangayLabels: _showBarangayLabels,
                  showZoomReadout: _showZoomReadout,
                  mapMotion: _mapMotion,
                  onRebuildStyle: () => _rebuildStyleKey.value++,
                  onRefreshStats: () {
                    _debugStats.value = {
                      'Renderer': 'MapLibre (native)',
                      'Style': 'assets/maps/cebu_city.mbtiles',
                      'Max zoom': '14',
                      'Glyphs': 'NotoSans Regular/Medium/Italic',
                    };
                  },
                )
              : ProfilePage(konami: _konami),
        );
    }
  }

  
  Widget _pageLayer(int index, Offset offset, {required bool interactive}) {
    return FractionalTranslation(
      
      
      
      
      key: ValueKey<int>(index),
      translation: offset,
      child: IgnorePointer(
        ignoring: !interactive,
        child: TickerMode(
          enabled: interactive,
          child: _pageAt(index),
        ),
      ),
    );
  }

  
  
  
  Widget _buildPageStack() {
    final t = _slideController.value;
    final direction = _forward ? 1.0 : -1.0;
    final incoming = _destIndex;
    final outgoing = _leavingPage;
    final layers = <Widget>[
      for (final index in _builtPages)
        if (index != incoming && index != outgoing)
          _pageLayer(index, Offset(direction * 2, 0), interactive: false),
      if (outgoing != null)
        _pageLayer(outgoing, Offset(-direction * t, 0), interactive: true),
      _pageLayer(incoming, Offset(direction * (1 - t), 0), interactive: true),
    ];
    return Stack(fit: StackFit.expand, children: layers);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      extendBody: true, 
      drawer: NavigationDrawer(
        onDestinationSelected: (i) {
          Navigator.pop(context);
          
          _goTo(i == 0 ? _homePage : _profileSlot);
        },
        children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('NavigationDrawer',
                style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          const NavigationDrawerDestination(
              icon: Icon(Icons.home_outlined), label: Text('Home')),
          const NavigationDrawerDestination(
              icon: Icon(Icons.person_outline), label: Text('Profile')),
          const Divider(),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text('Examples',
                style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: const Text('Settings'),
            onTap: () => _drawerExample(context, 'Settings'),
          ),
          ListTile(
            leading: const Icon(Icons.notifications_outlined),
            title: const Text('Notifications'),
            onTap: () => _drawerExample(context, 'Notifications'),
          ),
          ListTile(
            leading: const Icon(Icons.help_outline),
            title: const Text('Help & feedback'),
            onTap: () => _drawerExample(context, 'Help & feedback'),
          ),
          ListTile(
            leading: const Icon(Icons.science_outlined),
            title: const Text('Researcher (record route)'),
            onTap: () {
              Navigator.pop(context);
              _homeActive.value = false;
              unawaited(Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => const ResearcherPage()),
              ).then((_) => _homeActive.value = _currentPage == _homePage));
            },
          ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('About'),
            onTap: () {
              Navigator.pop(context);
              showAboutDialog(
                context: context,
                applicationName: 'SeeRuta',
                applicationVersion: kAppVersion,
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            AnimatedBuilder(
              animation: _shakeController,
              builder: (_, child) {
                final t = _shakeController.value;
                final dx =
                    _shaking ? sin(t * pi * 10) * (1 - t) * 14 : 0.0;
                final dy =
                    _shaking ? sin(t * pi * 13 + 1.0) * (1 - t) * 10 : 0.0;
                return Transform.translate(
                  offset: Offset(dx, dy),
                  child: child,
                );
              },
              child: AnimatedBuilder(
                animation: _slideController,
                builder: (_, _) => _buildPageStack(),
              ),
            ),
            if (_rising)
              const Positioned.fill(
                child: IgnorePointer(child: GraveParticles()),
              ),
          ],
        ),
      ),
      
      bottomNavigationBar: PillNavBar(
        
        center: NavBarCenterButton(
          icon: Icons.my_location,
          tooltip: 'Show my location',
          onPressed: () {
            
            
            if (_destIndex != _homePage) _slideTo(_homePage);
            _locateRequests.value++;
          },
        ),
        left: [
          NavBarButton(
            icon: Icons.home_outlined,
            selectedIcon: Icons.home_rounded,
            label: 'Home',
            selected: _destIndex == _homePage,
            onTap: () => _goTo(_homePage),
          ),
          NavBarButton(
            icon: Icons.map,
            selectedIcon: Icons.map_rounded,
            label: 'Barangays',
            selected: _destIndex == _barangayPage,
            onTap: () => _goTo(_barangayPage),
          ),
        ],
        right: [
          NavBarButton(
            icon: Icons.photo_camera_outlined,
            selectedIcon: Icons.photo_camera_rounded,
            label: 'Camera',
            selected: _destIndex == _cameraDemoPage,
            onTap: () => _goTo(_cameraDemoPage),
          ),
          
          _adminUnlocked
              ? NavBarButton(
                  icon: Icons.admin_panel_settings_outlined,
                  selectedIcon: Icons.admin_panel_settings,
                  label: 'Admin',
                  selected: _destIndex == _profileSlot,
                  onTap: () => _goTo(_profileSlot),
                )
              : NavBarButton(
                  icon: Icons.person_outline_rounded,
                  selectedIcon: Icons.person_rounded,
                  label: 'Profile',
                  selected: _destIndex == _profileSlot,
                  onTap: () => _goTo(_profileSlot),
                ),
        ],
      ),
    );
  }
}
