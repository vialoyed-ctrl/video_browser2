package io.flutter.plugins.videoplayer;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.okhttp.OkHttpDataSource;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import okhttp3.ConnectionPool;
import okhttp3.Dispatcher;
import okhttp3.OkHttpClient;

/**
 * Shared OkHttpClient for ExoPlayer playback and Media3 preloading.
 * Enables HTTP/2 multiplexing, TLS session reuse, and persistent connection pooling across
 * HLS segments and video transitions.
 */
@UnstableApi
final class SharedOkHttpClient {
  private static final int CONNECT_TIMEOUT_SECONDS = 6;
  private static final int READ_TIMEOUT_SECONDS = 15;
  private static final int WRITE_TIMEOUT_SECONDS = 15;

  private static volatile OkHttpClient instance;
  private static volatile OkHttpClient preloadInstance;

  private SharedOkHttpClient() {}

  @NonNull
  static OkHttpClient getInstance() {
    OkHttpClient client = instance;
    if (client == null) {
      synchronized (SharedOkHttpClient.class) {
        client = instance;
        if (client == null) {
          Dispatcher dispatcher = new Dispatcher();
          dispatcher.setMaxRequests(64);
          dispatcher.setMaxRequestsPerHost(12);
          client =
              new OkHttpClient.Builder()
                  .dispatcher(dispatcher)
                  .connectionPool(new ConnectionPool(12, 5, TimeUnit.MINUTES))
                  .connectTimeout(CONNECT_TIMEOUT_SECONDS, TimeUnit.SECONDS)
                  .readTimeout(READ_TIMEOUT_SECONDS, TimeUnit.SECONDS)
                  .writeTimeout(WRITE_TIMEOUT_SECONDS, TimeUnit.SECONDS)
                  .followRedirects(true)
                  .followSslRedirects(true)
                  .retryOnConnectionFailure(true)
                  .build();
          instance = client;
        }
      }
    }
    return client;
  }

  @NonNull
  static OkHttpClient getPreloadInstance() {
    OkHttpClient client = preloadInstance;
    if (client == null) {
      synchronized (SharedOkHttpClient.class) {
        client = preloadInstance;
        if (client == null) {
          Dispatcher preloadDispatcher = new Dispatcher();
          preloadDispatcher.setMaxRequests(16);
          preloadDispatcher.setMaxRequestsPerHost(4);
          client = getInstance().newBuilder().dispatcher(preloadDispatcher).build();
          preloadInstance = client;
        }
      }
    }
    return client;
  }

  @NonNull
  static OkHttpDataSource.Factory createPreloadFactory(
      @NonNull Map<String, String> headers, @Nullable String userAgent) {
    OkHttpDataSource.Factory factory = new OkHttpDataSource.Factory(getPreloadInstance());
    if (userAgent != null && !userAgent.isEmpty()) {
      factory.setUserAgent(userAgent);
    }
    if (!headers.isEmpty()) {
      factory.setDefaultRequestProperties(headers);
    }
    return factory;
  }

  @NonNull
  static OkHttpDataSource.Factory createFactory(
      @NonNull Map<String, String> headers, @Nullable String userAgent) {
    OkHttpDataSource.Factory factory = new OkHttpDataSource.Factory(getInstance());
    if (userAgent != null && !userAgent.isEmpty()) {
      factory.setUserAgent(userAgent);
    }
    if (!headers.isEmpty()) {
      factory.setDefaultRequestProperties(headers);
    }
    return factory;
  }
}
