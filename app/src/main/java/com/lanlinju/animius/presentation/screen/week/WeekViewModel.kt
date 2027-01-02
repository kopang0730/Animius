package com.lanlinju.animius.presentation.screen.week

import android.content.Context
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.workDataOf
import com.lanlinju.animius.R
import com.lanlinju.animius.domain.model.Anime
import com.lanlinju.animius.domain.repository.AnimeRepository
import com.lanlinju.animius.util.AndroidReleases
import com.lanlinju.animius.util.KEY_DOWNLOAD_UPDATE_URL
import com.lanlinju.animius.util.Resource
import com.lanlinju.animius.util.toast
import com.lanlinju.animius.work.UpdateWorker
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import javax.inject.Inject

@HiltViewModel
class WeekViewModel @Inject constructor(
    private val repository: AnimeRepository,
) : ViewModel() {
    private val _weekDataMap: MutableStateFlow<Resource<Map<Int, List<Anime>>>> =
        MutableStateFlow(value = Resource.Loading)
    val weekDataMap: StateFlow<Resource<Map<Int, List<Anime>>>> get() = _weekDataMap

    private val _isUpdateAvailable: MutableStateFlow<Boolean> = MutableStateFlow(value = false)
    val isUpdateAvailable: StateFlow<Boolean> get() = _isUpdateAvailable

    private val _isUpdateCheckInProgress: MutableStateFlow<Boolean> =
        MutableStateFlow(value = false)
    val isUpdateCheckInProgress: StateFlow<Boolean> get() = _isUpdateCheckInProgress

    private lateinit var updateDownloadUrl: String
    lateinit var updateDescription: String
    lateinit var updateVersionName: String

    private var request: kotlinx.coroutines.Job? = null

    fun loadIfNeeded() {
        if (request == null) getWeekData()
    }

    private fun getWeekData() {
        request?.cancel()
        request = viewModelScope.launch {
            val data = repository.getWeekData()
            if (coroutineContext[kotlinx.coroutines.Job]?.isActive == true) _weekDataMap.value = data
        }
    }

    fun refresh() {
        _weekDataMap.value = Resource.Loading
        getWeekData()
    }

    fun checkVersionUpdate(context: Context) {

        _isUpdateCheckInProgress.value = true

        viewModelScope.launch {
            try {
                val update = AndroidReleases.check()
                _isUpdateCheckInProgress.value = false
                if (update == null) {
                    _isUpdateAvailable.value = false
                    context.toast(R.string.no_new_version)
                    return@launch
                }
                updateDownloadUrl = update.url
                updateDescription = update.description
                updateVersionName = update.version
                _isUpdateAvailable.value = true
            } catch (_: Exception) {
                _isUpdateCheckInProgress.value = false
                context.toast(R.string.check_updates_failed)
            }
        }
    }

    fun downloadVersionUpdate(context: Context, lifecycleOwner: LifecycleOwner) {
        dismissVersionUpdateDialog()

        val updateWorkRequest = OneTimeWorkRequestBuilder<UpdateWorker>()
            .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
            .setInputData(workDataOf(KEY_DOWNLOAD_UPDATE_URL to updateDownloadUrl))
            .build()

        val workManager = WorkManager.getInstance(context)
        workManager.enqueueUniqueWork("updateWork", ExistingWorkPolicy.REPLACE, updateWorkRequest)

        workManager.getWorkInfosForUniqueWorkLiveData("updateWork")
            .observe(lifecycleOwner) { listOfWorkInfo ->
                // If there are no matching work info, do nothing
                if (listOfWorkInfo == null || listOfWorkInfo.isEmpty()) {
                    return@observe
                }

                for (workInfo in listOfWorkInfo) {
                    if (workInfo.state.isFinished) {
                        if (workInfo.state == WorkInfo.State.FAILED) {
                            context.toast(R.string.download_software_failed)
                        }
                    }
                }
            }

        context.toast(R.string.downloading_updates)
    }

    fun dismissVersionUpdateDialog() {
        _isUpdateAvailable.value = false
    }

    fun dismissLoadingIndicationDialog() {
        _isUpdateCheckInProgress.value = false
    }
}
