package local.guzq.claudepanel

import android.content.Context
import okhttp3.OkHttpClient
import java.security.KeyStore
import java.security.SecureRandom
import java.security.cert.CertificateFactory
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager

internal object BridgeHttp {
    @Volatile
    private var shared: OkHttpClient? = null

    @Volatile
    private var wsShared: OkHttpClient? = null

    fun client(context: Context): OkHttpClient {
        shared?.let { return it }
        synchronized(this) {
            shared?.let { return it }
            val factory = CertificateFactory.getInstance("X.509")
            val certificate = context.applicationContext.resources
                .openRawResource(R.raw.bridge_cert)
                .use { factory.generateCertificate(it) }
            val keyStore = KeyStore.getInstance(KeyStore.getDefaultType())
            keyStore.load(null, null)
            keyStore.setCertificateEntry("claude-bridge", certificate)
            val trustManagerFactory = TrustManagerFactory.getInstance(
                TrustManagerFactory.getDefaultAlgorithm()
            )
            trustManagerFactory.init(keyStore)
            val trustManager = trustManagerFactory.trustManagers
                .filterIsInstance<X509TrustManager>()
                .first()
            val sslContext = SSLContext.getInstance("TLS")
            sslContext.init(null, arrayOf(trustManager), SecureRandom())
            val client = OkHttpClient.Builder()
                .sslSocketFactory(sslContext.socketFactory, trustManager)
                .connectTimeout(15, TimeUnit.SECONDS)
                .readTimeout(90, TimeUnit.SECONDS)
                .callTimeout(120, TimeUnit.SECONDS)
                .build()
            shared = client
            return client
        }
    }

    fun webSocketClient(context: Context): OkHttpClient {
        wsShared?.let { return it }
        synchronized(this) {
            wsShared?.let { return it }
            val client = client(context).newBuilder()
                .readTimeout(0, TimeUnit.MILLISECONDS)
                .callTimeout(0, TimeUnit.MILLISECONDS)
                .pingInterval(20, TimeUnit.SECONDS)
                .build()
            wsShared = client
            return client
        }
    }
}
