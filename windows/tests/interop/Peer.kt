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
    val merged = state.merge(SyncState(items = mapOf("/detail/100" to new)))
    println(Base64.getEncoder().encodeToString(account.seal(merged)))
}
