import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';

/// Branded startup loading screen shown while Firebase initializes and the app
/// checks the signed-in user's status.
class StartupLoadingScreen extends StatelessWidget {
  const StartupLoadingScreen({
    super.key,
    this.errorMessage,
    this.onRetry,
  });

  static const String logoAssetPath = 'assets/images/sharevel_logo.png';

  final String? errorMessage;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final hasError = errorMessage != null;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final horizontalPadding =
                (constraints.maxWidth * 0.14).clamp(24.0, 64.0);
            final maxLogoWidth =
                (constraints.maxWidth - horizontalPadding * 2).clamp(120.0, 280.0);
            final maxLogoHeight =
                (constraints.maxHeight * 0.28).clamp(56.0, 120.0);

            final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
            final decodedLogoWidth =
                (maxLogoWidth * devicePixelRatio).round().clamp(1, 1024);

            return Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: horizontalPadding,
                  vertical: 24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: maxLogoWidth,
                        maxHeight: maxLogoHeight,
                      ),
                      child: Image.asset(
                        logoAssetPath,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.high,
                        cacheWidth: decodedLogoWidth,
                        semanticLabel: 'Sharevel',
                      ),
                    ),
                    const SizedBox(height: 28),
                    if (!hasError)
                      const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: AppColors.mintAccent,
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: Container(
                          padding: const EdgeInsets.all(20),
                          decoration: AppColors.cardDecoration(radius: 18),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.error_outline,
                                size: 32,
                                color: AppColors.negative,
                              ),
                              const SizedBox(height: 10),
                              const Text(
                                'Could not start the app',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                errorMessage!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 13,
                                  height: 1.4,
                                  color: AppColors.muted,
                                ),
                              ),
                              if (onRetry != null) ...[
                                const SizedBox(height: 16),
                                FilledButton(
                                  onPressed: onRetry,
                                  child: const Text('Retry'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
