package ch.getclav.quiz

import android.content.res.AssetManager
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

// Clav-Design, dieselben Farben wie im Web (server/public/style.css): Tinte als Grund, Kalk für Karten, Messing sparsam.
val Ink = Color(0xFF15191C)
val Brass = Color(0xFFC29A3E)
val Kalk = Color(0xFFF4F0E8)
val Good = Color(0xFF1F6B3A)
val Bad = Color(0xFF8E2F2A)
val Soft = Color(0xFF9AA7AB)
val CardSoft = Color(0xFF5B6367)
val Quiet = Color(0xFFE6E0D4)
val CardLine = Color(0xFFC9C3B6)

// Messing, Bergsee, Ziegel, Schiefer. Ziegel ergänzt die Clav-Palette, weil vier Antworten vier Farben brauchen.
val TileFaces = listOf(Brass, Color(0xFF2F6F78), Color(0xFFA6523A), Color(0xFF33434A))
val TileTexts = listOf(Ink, Color.White, Color.White, Color.White)

/** Outfit für Titel, Inter für Text. */
object Fonts {
    private lateinit var outfit: FontFamily
    private lateinit var inter: FontFamily

    fun load(assets: AssetManager) {
        outfit = family("Outfit.ttf", assets)
        inter = family("Inter.ttf", assets)
    }

    @OptIn(ExperimentalTextApi::class)
    private fun family(file: String, assets: AssetManager) = FontFamily(
        listOf(FontWeight.Normal, FontWeight.SemiBold, FontWeight.Bold).map {
            Font(file, assets, it, variationSettings = FontVariation.Settings(FontVariation.weight(it.weight)))
        },
    )

    fun title(size: Int, weight: FontWeight = FontWeight.Bold) =
        TextStyle(fontFamily = outfit, fontSize = size.sp, lineHeight = (size * 1.2).sp, fontWeight = weight)

    fun text(size: Int = 17, weight: FontWeight = FontWeight.Normal) =
        TextStyle(fontFamily = inter, fontSize = size.sp, lineHeight = (size * 1.4).sp, fontWeight = weight)
}

@Composable
fun ClavTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = darkColorScheme(primary = Brass, onPrimary = Ink, background = Ink, surface = Ink, onSurface = Kalk)) {
        CompositionLocalProvider(LocalTextStyle provides Fonts.text(), content = content)
    }
}

/** Flacher Knopf, der beim Drücken sofort leicht nachgibt. */
@Composable
fun ClavButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    face: Color = Brass,
    text: Color = Ink,
    content: @Composable RowScope.() -> Unit,
) {
    val touch = remember { MutableInteractionSource() }
    val pressed by touch.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.97f else 1f, label = "Druck")
    Button(
        onClick = onClick,
        modifier = modifier.fillMaxWidth().graphicsLayer { scaleX = scale; scaleY = scale },
        enabled = enabled,
        shape = RoundedCornerShape(10.dp),
        colors = ButtonDefaults.buttonColors(face, text, face.copy(alpha = 0.5f), text.copy(alpha = 0.5f)),
        contentPadding = PaddingValues(horizontal = 18.dp, vertical = 15.dp),
        interactionSource = touch,
    ) {
        CompositionLocalProvider(LocalTextStyle provides Fonts.title(20, FontWeight.SemiBold)) { content() }
    }
}

@Composable
fun ClavButton(label: String, enabled: Boolean = true, onClick: () -> Unit) = ClavButton(onClick, enabled = enabled) { Text(label) }

@Composable
fun Pill(text: String, sun: Boolean = false) {
    Surface(
        shape = RoundedCornerShape(8.dp),
        color = if (sun) Brass else Color.Transparent,
        contentColor = if (sun) Ink else Kalk,
        border = if (sun) null else BorderStroke(1.dp, Kalk.copy(alpha = 0.3f)),
    ) {
        Text(text, Modifier.padding(horizontal = 12.dp, vertical = 6.dp), style = Fonts.text(15, FontWeight.SemiBold), maxLines = 1)
    }
}

/** Helle Karte für alles, was man ausfüllt. */
@Composable
fun Card(content: @Composable ColumnScope.() -> Unit) {
    Surface(shape = RoundedCornerShape(12.dp), color = Kalk, contentColor = Ink) {
        Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp), content = content)
    }
}

/** Beschriftetes Eingabefeld auf der hellen Karte. */
@Composable
fun Field(
    label: String,
    value: String,
    onChange: (String) -> Unit,
    placeholder: String,
    keyboard: KeyboardOptions,
    big: Boolean = false,
    secret: Boolean = false,
    actions: KeyboardActions = KeyboardActions.Default,
) {
    val style = if (big) Fonts.title(28).copy(textAlign = TextAlign.Center) else Fonts.text()
    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
        // Das Feld trägt denselben Namen; sonst liest TalkBack ihn doppelt vor.
        Text(label, Modifier.clearAndSetSemantics {}, style = Fonts.text(15, FontWeight.Bold))
        OutlinedTextField(
            value,
            onChange,
            Modifier.fillMaxWidth().semantics { contentDescription = label },
            textStyle = style,
            placeholder = { Text(placeholder, Modifier.fillMaxWidth().clearAndSetSemantics {}, style = style) },
            visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
            keyboardOptions = keyboard,
            keyboardActions = actions,
            singleLine = true,
            shape = RoundedCornerShape(8.dp),
            colors = OutlinedTextFieldDefaults.colors(
                focusedTextColor = Ink, unfocusedTextColor = Ink,
                focusedContainerColor = Color.White, unfocusedContainerColor = Color.White,
                focusedPlaceholderColor = CardLine, unfocusedPlaceholderColor = CardLine,
                focusedBorderColor = Ink, unfocusedBorderColor = CardLine, cursorColor = Ink,
            ),
        )
    }
}

@Composable
fun Brand() {
    Image(painterResource(R.drawable.logo), "Clav Quiz", Modifier.height(40.dp).semantics { heading() })
}
