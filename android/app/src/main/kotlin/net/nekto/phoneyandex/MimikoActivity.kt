package net.nekto.phoneyandex

import android.os.Bundle
import com.ryanheise.audioservice.AudioServiceActivity
import com.ryanheise.audioservice.MimikoMediaButtons

/**
 * AudioServiceActivity — требование плагина audio_service, поэтому свой класс
 * наследуется от него, а не от FlutterActivity.
 *
 * Обработчики `net.nekto.mimiko/platform` живут в [MimikoApplication] и
 * регистрируются во всех движках через `MimikoNativePlugin`, а активность здесь
 * держит high-refresh-rate окна и подстраховывает перехват медиа-кнопок.
 */
class MimikoActivity : AudioServiceActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applyRefreshRate()
        window.decorView.post { applyRefreshRate() }
    }

    override fun onResume() {
        super.onResume()
        MimikoMediaButtons.install()
        applyRefreshRate()
    }

    private fun applyRefreshRate() {
        (application as? MimikoApplication)?.applyCurrentFrameRate(this)
    }
}
