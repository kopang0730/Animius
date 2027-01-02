import com.lanlinju.animius.sync.*
import java.util.Base64

fun main() {
    val account = SyncAccount(readln())
    val state = account.open(Base64.getDecoder().decode(readln()))
    check(state.items.getValue("/voddetail/test/").episodes.getValue("/vodplay/test/3/7/").position == 93500L)
    val old = state.items.getValue("/detail/100")
    val ep = "/play/100/2/4"
    val rewind = old.episodes.getValue(ep).copy(at = 30L, position = 24000L)
    val new = old.copy(unstar = 40L, episodes = mapOf(ep to rewind))
    val extras = state.partition(true).items
    check(extras.keys.map(::sourceFor).toSet() == setOf("Girigiri", "AnimeX", "Sorani"))
    val changed = extras.mapValues { (_, show) ->
        check(show.star == 10L && show.episodes.values.single().position == 96500L)
        show.copy(unstar = 50, episodes = show.episodes.mapValues { it.value.copy(at = 51, position = 33000, duration = 0) })
    }
    val merged = state.merge(SyncState(items = changed + ("/detail/100" to new)))
    println(Base64.getEncoder().encodeToString(account.seal(merged)))
}
