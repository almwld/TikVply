import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';
import 'package:video_player_media_kit/video_player_media_kit.dart';

import 'core/routes/app_routes.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/dark_theme.dart';
import 'providers/theme_provider.dart';
import 'providers/auth_provider.dart';
import 'providers/feed_provider.dart';
import 'providers/notification_provider.dart';
import 'providers/upload_provider.dart';
import 'providers/video_settings_provider.dart';
import 'screens/splash/splash_screen.dart';
import 'screens/feed/feed_screen.dart';
import 'screens/search/search_screen.dart';
import 'screens/notifications/notifications_screen.dart';
import 'screens/profile/profile_screen.dart';
import 'screens/profile/edit_profile_screen.dart';
import 'screens/upload/upload_screen.dart';
import 'screens/settings/settings_screen.dart';
import 'services/media_playback_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize libmpv/media_kit directly for the robust device-media player.
  // Keep video_player_media_kit initialized as well for the existing feed player.
  MediaKit.ensureInitialized();
  MediaPlaybackService.initialize();
  VideoPlayerMediaKit.ensureInitialized(android: true);

  await SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const TikVplyApp());
}

class TikVplyApp extends StatelessWidget {
  const TikVplyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => VideoProvider()),
        ChangeNotifierProvider(create: (_) => VideoSettingsProvider()),
        ChangeNotifierProvider(create: (_) => NotificationProvider()),
        ChangeNotifierProvider(create: (_) => UploadProvider()),
      ],
      child: Consumer<ThemeProvider>(
        builder: (context, theme, _) => MaterialApp(
          title: 'Tikreelsd Player',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: DarkTheme.darkTheme,
          themeMode: theme.themeMode,
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          localeResolutionCallback: (_, supported) => supported.first,
          builder: (context, child) {
            final isDark = Theme.of(context).brightness == Brightness.dark;
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
                statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
              ),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: child ?? const SizedBox.shrink(),
              ),
            );
          },
          initialRoute: AppRoutes.splash,
          onGenerateRoute: (settings) => MaterialPageRoute(
            settings: settings,
            builder: (_) => _getPage(settings.name, settings.arguments),
          ),
        ),
      ),
    );
  }

  Widget _getPage(String? route, Object? args) {
    switch (route) {
      case AppRoutes.splash:
        return const SplashScreen();
      case AppRoutes.main:
      case AppRoutes.home:
        return const MainScreen();
      case AppRoutes.feed:
        return const FeedScreen();
      case AppRoutes.search:
        return const SearchScreen();
      case AppRoutes.notifications:
        return const NotificationsScreen();
      case AppRoutes.profile:
        return const ProfileScreen();
      case AppRoutes.editProfile:
        return const EditProfileScreen();
      case AppRoutes.upload:
        return const UploadScreen();
      case AppRoutes.settings:
        return const SettingsScreen();
      case AppRoutes.userProfile:
        return UserProfileScreen(userId: args is String ? args : 'unknown');
      default:
        return const MainScreen();
    }
  }
}
