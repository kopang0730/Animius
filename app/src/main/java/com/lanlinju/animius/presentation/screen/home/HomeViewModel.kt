package com.lanlinju.animius.presentation.screen.home

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.lanlinju.animius.data.remote.parse.AnimeCatalog
import com.lanlinju.animius.data.remote.parse.CatalogFilter
import com.lanlinju.animius.domain.model.*
import com.lanlinju.animius.domain.repository.AnimeRepository
import com.lanlinju.animius.domain.repository.RoomRepository
import com.lanlinju.animius.presentation.navigation.PlayerParameters
import com.lanlinju.animius.sync.LibrarySync
import com.lanlinju.animius.util.Resource
import com.lanlinju.animius.util.SourceHolder
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import javax.inject.Inject

@HiltViewModel
class HomeViewModel @Inject constructor(
    private val repository: AnimeRepository,
    private val room: RoomRepository,
    val sync: LibrarySync
) : ViewModel() {
    val recent = MutableStateFlow<History?>(null)
    var feed by mutableStateOf<Resource<List<Home>>>(Resource.Loading)
        private set
    var shows by mutableStateOf(emptyList<Anime>())
        private set
    var loading by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set
    var hasNext by mutableStateOf(false)
        private set
    private var filter: CatalogFilter? = null
    private var page = 0
    private var catalogJob: Job? = null
    private var feedJob: Job? = null

    init {
        viewModelScope.launch {
            room.getHistories().collect { records ->
                recent.value = records.firstOrNull { it.lastEpisodeUrl.isNotBlank() }
            }
        }
    }

    fun loadFeed(reload: Boolean = false) {
        if (!reload && !SourceHolder.isSourceChanged && feedJob != null) return
        SourceHolder.isSourceChanged = false
        feedJob?.cancel()
        feed = Resource.Loading
        feedJob = viewModelScope.launch {
            val data = repository.getHomeData()
            if (isActive) feed = data
        }
    }

    fun browse(selection: CatalogFilter, reset: Boolean = false) {
        if (!reset && filter == selection) return
        catalogJob?.cancel()
        filter = selection
        shows = emptyList()
        page = 0
        hasNext = true
        loading = false
        more()
    }

    fun more() {
        val query = filter ?: return
        if (loading || !hasNext) return
        failed = false
        loading = true
        catalogJob = viewModelScope.launch {
            try {
                val result = withTimeoutOrNull(15000) { AnimeCatalog.load(query, page + 1) }
                    ?: error("目录请求超时")
                val combined = (shows + result.shows).distinctBy { it.detailUrl }
                hasNext = result.hasNext && combined.size > shows.size
                shows = combined
                page++
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                failed = true
            } finally {
                if (isActive) loading = false
            }
        }
    }

    suspend fun resume(record: History): String {
        // Keep the matching playlist for auto-next. Never fall back to episode 1
        // when the provider changes its listing or is slow to return details.
        val detail = withTimeoutOrNull(5000) {
            repository.getAnimeDetail(record.detailUrl, record.sourceMode).data
        }
        val episodes = detail?.channels?.values?.firstOrNull { line ->
            line.any { it.url == record.lastEpisodeUrl }
        } ?: detail?.episodes?.takeIf { line -> line.any { it.url == record.lastEpisodeUrl } }
            ?: listOf(Episode(record.lastEpisodeName, record.lastEpisodeUrl, record.lastPositionMs, true))
        return PlayerParameters.serialize(record.title, episodes.indexOfFirst { it.url == record.lastEpisodeUrl },
            episodes, record.sourceMode)
    }
}
