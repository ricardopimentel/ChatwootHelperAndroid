import 'package:dio/dio.dart';
import '../storage/storage_service.dart';

class ApiClient {
  static Dio? _dio;

  static Future<Dio> getInstance() async {
    if (_dio != null) return _dio!;

    final baseUrl = await StorageService.getUrl() ?? '';
    final token = await StorageService.getToken() ?? '';

    _dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 20),
        headers: {
          'api_access_token': token,
          'Content-Type': 'application/json; charset=utf-8',
          'Accept': 'application/json',
        },
      ),
    );

    _dio!.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          // Atualiza token dinamicamente
          final currentToken = await StorageService.getToken();
          if (currentToken != null && currentToken.isNotEmpty) {
            options.headers['api_access_token'] = currentToken;
          }
          return handler.next(options);
        },
        onError: (DioException e, handler) {
          // Tratamento amigável de erros
          return handler.next(e);
        },
      ),
    );

    return _dio!;
  }

  static void reset() {
    _dio = null;
  }
}
