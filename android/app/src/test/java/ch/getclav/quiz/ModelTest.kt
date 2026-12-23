package ch.getclav.quiz

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ModelTest {
    private fun estimate(min: Double?, max: Double?) = Question(text = "?", seconds = 10, type = "estimate", unit = "Fl.", min = min, max = max)

    @Test
    fun sliderSnapsInsideItsRange() {
        val whole = estimate(0.0, 500.0)
        assertEquals(240.0, whole.snap(239.6), 0.0)
        assertEquals(500.0, whole.snap(900.0), 0.0)
        assertEquals(0.37, estimate(0.0, 1.0).snap(0.3712), 1e-9)
        assertNull(estimate(5.0, null).range)
        assertNull(estimate(5.0, 5.0).range)
    }

    @Test
    fun answersInWords() {
        assertEquals("240 Fl.", estimate(null, null).answerText(240.0))
        assertEquals("B: Gutedel", Question("?", seconds = 10, type = "choice", options = listOf("Merlot", "Gutedel")).answerText(1.0))
    }

    @Test
    fun readsTheServersView() {
        val view = json.decodeFromString<GameView>(
            """{"title":"T","phase":"reveal","q":0,"total":2,"players":[{"name":"Ben","score":900}],"wait_ms":3000,"left_ms":5000,"neu":1,
            "question":{"type":"choice","text":"?","image":null,"seconds":5,"options":["a","b"],"correct":1,"counts":[0,1]},
            "me":{"name":"Ben","score":900,"rank":1,"answer":1.0,"streak":1,"hits":1,"points":900,"moved":null}}""",
        )
        assertEquals(3000L, view.waitMs)
        assertEquals(5000L, view.leftMs)
        assertTrue(view.hit!!)
    }
}
