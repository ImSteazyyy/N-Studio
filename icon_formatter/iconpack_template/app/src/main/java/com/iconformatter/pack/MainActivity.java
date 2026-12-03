package com.iconformatter.pack;

import android.app.Activity;
import android.app.Dialog;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Insets;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Typeface;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.os.Build;
import android.os.Bundle;
import android.text.Editable;
import android.text.TextUtils;
import android.text.TextWatcher;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowInsets;
import android.widget.BaseAdapter;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.GridView;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;

/**
 * Icon pack browser: every icon of the pack with the app it belongs to
 * (label, package, and whether that app is installed on this phone).
 * Data comes from assets/mapping.json written by N-Studio. Colours follow the
 * system theme (res/values and res/values-night, tokens of N-Studio's design).
 */
public class MainActivity extends Activity {

    static final class Item {
        String label, pkg, drawable;
        int res;
        boolean installed;
    }

    private final List<Item> all = new ArrayList<>();
    private final List<Item> shown = new ArrayList<>();
    private BaseAdapter adapter;
    // query, filter and sort state, applied by applyFilter()
    private String query = "";
    private int filterMode; // 0 all, 1 installed, 2 missing
    private boolean sortInstalled;
    private int styleAccent = 0xFFBA4CD4;
    private final TextView[] filterChips = new TextView[3];
    private TextView sortChip;
    private ImageView clearButton;
    // texts, overridden by pack.json meta
    private String txtCopy = "Copia package", txtOpen = "Apri app", txtCopied = "Package copiato";
    private String txtAll = "Tutte", txtInstalled = "Installate", txtMissing = "Mancanti";
    private String txtSortName = "A–Z", txtSortInstalled = "Installate prima";

    private int dp(float v) {
        return (int) TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, getResources().getDisplayMetrics());
    }

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        load();
        if (state != null) {
            query = state.getString("query", "");
            filterMode = state.getInt("filter", 0);
            sortInstalled = state.getBoolean("sort", false);
        }

        int accent;
        try {
            accent = Color.parseColor(getString(R.string.accent));
        } catch (Exception e) {
            accent = 0xFFBA4CD4;
        }
        styleAccent = accent;
        // packs built on the phone share one base APK: name and texts come from assets/pack.json
        String packTitle = getString(R.string.app_name);
        boolean nothing = true;
        String subFmt = "%1$d icone · %2$d app installate su questo telefono";
        String searchHint = "Cerca per nome o package";
        try (InputStream in = getAssets().open("pack.json")) {
            JSONObject meta = new JSONObject(readAll(in));
            if (meta.has("accent")) styleAccent = Color.parseColor(meta.getString("accent"));
            if (meta.has("name")) packTitle = meta.getString("name");
            nothing = !"glass".equals(meta.optString("style", "nothing"));
            subFmt = meta.optString("sub", subFmt);
            searchHint = meta.optString("search", searchHint);
            txtCopy = meta.optString("copy", txtCopy);
            txtOpen = meta.optString("open", txtOpen);
            txtCopied = meta.optString("copied", txtCopied);
            txtAll = meta.optString("filter_all", txtAll);
            txtInstalled = meta.optString("filter_installed", txtInstalled);
            txtMissing = meta.optString("filter_missing", txtMissing);
            txtSortName = meta.optString("sort_name", txtSortName);
            txtSortInstalled = meta.optString("sort_installed", txtSortInstalled);
        } catch (Exception ignored) {
            // Windows build: values are compiled into the resources
        }
        int installedCount = 0;
        for (Item i : all) if (i.installed) installedCount++;
        String sub;
        try {
            sub = String.format(Locale.ROOT, subFmt, all.size(), installedCount);
        } catch (Exception e) {
            sub = "";
        }

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(getColor(R.color.pack_page));
        root.setPadding(dp(16), dp(8), dp(16), 0);

        // large header, centred like N-Studio's page titles
        TextView title = new TextView(this);
        title.setText(packTitle);
        title.setGravity(Gravity.CENTER);
        title.setMaxLines(2);
        title.setEllipsize(TextUtils.TruncateAt.END);
        title.setTextColor(getColor(R.color.pack_text));
        Typeface serif = null;
        if (nothing) {
            try {
                serif = Typeface.createFromAsset(getAssets(), "fonts/InstrumentSerif-Regular.ttf");
            } catch (Exception ignored) {
            }
        }
        if (serif != null) {
            title.setTypeface(serif);
            title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 32);
            title.setLetterSpacing(-0.01f);
        } else {
            title.setTypeface(Typeface.create("sans-serif", Typeface.BOLD));
            title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 30);
            title.setLetterSpacing(-0.03f);
        }
        root.addView(title, matchWrap());

        TextView subtitle = text(sub, 14, getColor(R.color.pack_text2));
        subtitle.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams sp = matchWrap();
        sp.topMargin = dp(4);
        sp.bottomMargin = dp(16);
        root.addView(subtitle, sp);

        // search pill: card fill, no border, 48 dp, magnifier and clear button
        LinearLayout searchBox = new LinearLayout(this);
        searchBox.setOrientation(LinearLayout.HORIZONTAL);
        searchBox.setGravity(Gravity.CENTER_VERTICAL);
        searchBox.setPadding(dp(16), 0, dp(4), 0);
        searchBox.setBackground(pill(getColor(R.color.pack_card), dp(24)));
        ImageView searchIcon = icon(new Glyph(Glyph.SEARCH, dp(20), getColor(R.color.pack_text3), 0), 20);
        LinearLayout.LayoutParams iconLp = new LinearLayout.LayoutParams(dp(20), dp(20));
        iconLp.rightMargin = dp(12);
        searchBox.addView(searchIcon, iconLp);
        EditText search = new EditText(this);
        search.setBackground(null);
        search.setPadding(0, 0, 0, 0);
        search.setMinHeight(dp(48));
        search.setGravity(Gravity.CENTER_VERTICAL);
        search.setHint(searchHint);
        search.setHintTextColor(getColor(R.color.pack_text3));
        search.setTextColor(getColor(R.color.pack_text));
        search.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        search.setSingleLine(true);
        search.setText(query);
        searchBox.addView(search, new LinearLayout.LayoutParams(0, dp(48), 1f));
        clearButton = new ImageView(this);
        clearButton.setImageDrawable(new Glyph(Glyph.CLEAR, dp(20), getColor(R.color.pack_text2), 0));
        clearButton.setScaleType(ImageView.ScaleType.CENTER);
        clearButton.setBackground(new RippleDrawable(ColorStateList.valueOf(getColor(R.color.pack_ripple)), null, null));
        clearButton.setContentDescription(getString(R.string.pack_clear_search));
        clearButton.setVisibility(query.isEmpty() ? View.GONE : View.VISIBLE);
        clearButton.setOnClickListener(v -> search.setText(""));
        searchBox.addView(clearButton, new LinearLayout.LayoutParams(dp(48), dp(48)));
        root.addView(searchBox, matchWrap());
        search.addTextChangedListener(new TextWatcher() {
            @Override public void beforeTextChanged(CharSequence s, int a, int b, int c) {}
            @Override public void onTextChanged(CharSequence s, int a, int b, int c) {}
            @Override public void afterTextChanged(Editable s) {
                clearButton.setVisibility(s.length() == 0 ? View.GONE : View.VISIBLE);
                filter(s.toString());
            }
        });

        // filter chips and the sort chip: tonal pills in one row that scrolls sideways
        LinearLayout chips = new LinearLayout(this);
        chips.setOrientation(LinearLayout.HORIZONTAL);
        chips.setGravity(Gravity.CENTER_VERTICAL);
        String[] labels = {txtAll, txtInstalled, txtMissing};
        for (int k = 0; k < 3; k++) {
            final int mode = k;
            filterChips[k] = chip(labels[k]);
            filterChips[k].setOnClickListener(v -> setFilter(mode));
            chips.addView(filterChips[k], chipLp());
        }
        sortChip = chip("");
        sortChip.setOnClickListener(v -> toggleSort());
        chips.addView(sortChip, chipLp());
        HorizontalScrollView chipScroll = new HorizontalScrollView(this);
        chipScroll.setHorizontalScrollBarEnabled(false);
        chipScroll.setOverScrollMode(View.OVER_SCROLL_NEVER);
        chipScroll.addView(chips);
        LinearLayout.LayoutParams chipsRow = matchWrap();
        chipsRow.topMargin = dp(12);
        chipsRow.bottomMargin = dp(8);
        root.addView(chipScroll, chipsRow);
        refreshChips();

        // grid of cards: as many columns as fit, so landscape gets more
        final GridView grid = new GridView(this);
        grid.setNumColumns(GridView.AUTO_FIT);
        grid.setColumnWidth(dp(104));
        grid.setStretchMode(GridView.STRETCH_COLUMN_WIDTH);
        grid.setHorizontalSpacing(dp(8));
        grid.setVerticalSpacing(dp(8));
        grid.setSelector(new ColorDrawable(Color.TRANSPARENT));
        grid.setPadding(0, dp(8), 0, dp(16));
        grid.setClipToPadding(false);
        // cards fade out under the chips instead of being cut by a hard edge
        grid.setVerticalFadingEdgeEnabled(true);
        grid.setFadingEdgeLength(dp(16));
        grid.setOverScrollMode(View.OVER_SCROLL_NEVER);
        adapter = new BaseAdapter() {
            @Override public int getCount() { return shown.size(); }
            @Override public Object getItem(int p) { return shown.get(p); }
            @Override public long getItemId(int p) { return p; }

            @Override
            public View getView(int p, View convert, ViewGroup parent) {
                Item it = shown.get(p);
                LinearLayout cell = new LinearLayout(MainActivity.this);
                cell.setOrientation(LinearLayout.VERTICAL);
                cell.setGravity(Gravity.CENTER_HORIZONTAL);
                cell.setPadding(dp(12), dp(12), dp(12), dp(12));
                cell.setBackground(touchable(pill(getColor(R.color.pack_card), dp(24))));
                cell.setContentDescription(it.label + ", " + it.pkg + ", "
                        + getString(it.installed ? R.string.pack_installed : R.string.pack_not_installed));

                // the icon on a raised tile; installed apps get a small tonal check
                FrameLayout tile = new FrameLayout(MainActivity.this);
                tile.setBackground(pill(getColor(R.color.pack_raised), dp(16)));
                ImageView iv = new ImageView(MainActivity.this);
                if (it.res != 0) iv.setImageResource(it.res);
                tile.addView(iv, new FrameLayout.LayoutParams(dp(44), dp(44), Gravity.CENTER));
                if (it.installed) {
                    ImageView badge = icon(new Glyph(Glyph.CHECK, dp(16), styleAccent, tonal(styleAccent)), 16);
                    tile.addView(badge, new FrameLayout.LayoutParams(dp(16), dp(16), Gravity.BOTTOM | Gravity.END));
                }
                cell.addView(tile, new LinearLayout.LayoutParams(dp(72), dp(72)));

                TextView label = text(it.label, 14, getColor(R.color.pack_text));
                label.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
                label.setSingleLine(true);
                label.setEllipsize(TextUtils.TruncateAt.END);
                label.setGravity(Gravity.CENTER);
                LinearLayout.LayoutParams lp = matchWrap();
                lp.topMargin = dp(8);
                cell.addView(label, lp);

                TextView pkg = text(it.pkg.isEmpty() ? "—" : it.pkg, 12, getColor(R.color.pack_text2));
                pkg.setSingleLine(true);
                pkg.setEllipsize(TextUtils.TruncateAt.MIDDLE);
                pkg.setGravity(Gravity.CENTER);
                cell.addView(pkg, matchWrap());
                return cell;
            }
        };
        grid.setAdapter(adapter);
        grid.setOnItemLongClickListener((parent, view, pos, id) -> {
            showItemDialog(shown.get(pos));
            return true;
        });
        root.addView(grid, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        // edge-to-edge: the status bar and cutout push the header down and the
        // navigation bar or the keyboard pushes the last row of cards up
        root.setOnApplyWindowInsetsListener((v, in) -> {
            int[] s = insetsOf(in);
            v.setPadding(s[1] + dp(16), s[0] + dp(8), s[2] + dp(16), 0);
            grid.setPadding(0, dp(8), 0, s[3] + dp(16));
            return in;
        });
        if (Build.VERSION.SDK_INT >= 30) getWindow().setDecorFitsSystemWindows(false);

        filter(query);
        setContentView(root);
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        out.putString("query", query);
        out.putInt("filter", filterMode);
        out.putBoolean("sort", sortInstalled);
    }

    private void filter(String q) {
        query = q;
        applyFilter();
    }

    // shown = all, filtered by query and installed/missing, then sorted
    private void applyFilter() {
        String f = query.trim().toLowerCase(Locale.ROOT);
        shown.clear();
        for (Item i : all) {
            if (filterMode == 1 && !i.installed) continue;
            if (filterMode == 2 && i.installed) continue;
            if (f.isEmpty() || i.label.toLowerCase(Locale.ROOT).contains(f) || i.pkg.toLowerCase(Locale.ROOT).contains(f)) shown.add(i);
        }
        Collections.sort(shown, (a, b) -> {
            if (sortInstalled && a.installed != b.installed) return a.installed ? -1 : 1;
            return a.label.compareToIgnoreCase(b.label);
        });
        if (adapter != null) adapter.notifyDataSetChanged();
    }

    private void setFilter(int mode) {
        filterMode = mode;
        refreshChips();
        applyFilter();
    }

    private void toggleSort() {
        sortInstalled = !sortInstalled;
        refreshChips();
        applyFilter();
    }

    private void refreshChips() {
        for (int k = 0; k < 3; k++) styleChip(filterChips[k], k == filterMode);
        sortChip.setText(sortInstalled ? txtSortInstalled : txtSortName);
        styleChip(sortChip, sortInstalled);
    }

    private TextView chip(String text) {
        TextView t = new TextView(this);
        t.setText(text);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        t.setSingleLine(true);
        t.setGravity(Gravity.CENTER);
        t.setPadding(dp(16), 0, dp(16), 0);
        return t;
    }

    private LinearLayout.LayoutParams chipLp() {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(44));
        lp.rightMargin = dp(8);
        return lp;
    }

    // selected = the selection tone (`on`, as in NSegmented and ChoicePill); idle = control fill
    private void styleChip(TextView t, boolean selected) {
        t.setBackground(touchable(pill(getColor(selected ? R.color.pack_on : R.color.pack_control), dp(22))));
        t.setTextColor(getColor(selected ? R.color.pack_on_on : R.color.pack_text2));
        t.setSelected(selected);
    }

    // long press: app name, package and the actions, in an overlay card like the page
    private void showItemDialog(Item it) {
        Dialog d = new Dialog(this);
        d.requestWindowFeature(Window.FEATURE_NO_TITLE);
        d.getWindow().setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(24), dp(24), dp(24), dp(24));
        card.setMinimumWidth(dp(280));
        card.setBackground(pill(getColor(R.color.pack_overlay), dp(20)));
        TextView name = text(it.label, 22, getColor(R.color.pack_text));
        name.setTypeface(Typeface.create("sans-serif", Typeface.BOLD));
        card.addView(name, matchWrap());
        TextView pkg = text(it.pkg.isEmpty() ? "—" : it.pkg, 14, getColor(R.color.pack_text2));
        LinearLayout.LayoutParams pkgLp = matchWrap();
        pkgLp.topMargin = dp(4);
        pkgLp.bottomMargin = dp(16);
        card.addView(pkg, pkgLp);
        // shortcut: "open" only for installed apps that have a launcher entry
        Intent launch = it.installed ? getPackageManager().getLaunchIntentForPackage(it.pkg) : null;
        if (launch != null) {
            TextView open = button(txtOpen, true);
            open.setOnClickListener(v -> {
                startActivity(launch);
                d.dismiss();
            });
            card.addView(open);
        }
        TextView copy = button(txtCopy, false);
        copy.setOnClickListener(v -> {
            ClipboardManager cm = (ClipboardManager) getSystemService(CLIPBOARD_SERVICE);
            cm.setPrimaryClip(ClipData.newPlainText("package", it.pkg));
            Toast.makeText(this, txtCopied, Toast.LENGTH_SHORT).show();
            d.dismiss();
        });
        card.addView(copy);
        d.setContentView(card);
        d.show();
    }

    // dialog actions: the primary one a 52 dp pill in `on`, the other a 48 dp pill in `control`
    private TextView button(String text, boolean primary) {
        TextView t = new TextView(this);
        t.setText(text);
        t.setGravity(Gravity.CENTER);
        t.setSingleLine(true);
        t.setEllipsize(TextUtils.TruncateAt.END);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, primary ? 15 : 14);
        t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        t.setTextColor(getColor(primary ? R.color.pack_on_on : R.color.pack_text));
        t.setPadding(dp(16), 0, dp(16), 0);
        int h = primary ? 52 : 48;
        t.setBackground(touchable(pill(getColor(primary ? R.color.pack_on : R.color.pack_control), dp(h / 2f))));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(h));
        lp.topMargin = dp(8);
        t.setLayoutParams(lp);
        return t;
    }

    private TextView text(String s, int sp, int color) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        t.setTextColor(color);
        return t;
    }

    private ImageView icon(Drawable d, int dpSize) {
        ImageView v = new ImageView(this);
        v.setImageDrawable(d);
        v.setLayoutParams(new LinearLayout.LayoutParams(dp(dpSize), dp(dpSize)));
        return v;
    }

    private LinearLayout.LayoutParams matchWrap() {
        return new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
    }

    private static GradientDrawable pill(int color, int radius) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(color);
        g.setCornerRadius(radius);
        return g;
    }

    // ripple in the pill's own shape, so touches show on every tappable surface
    private Drawable touchable(Drawable content) {
        return new RippleDrawable(ColorStateList.valueOf(getColor(R.color.pack_ripple)), content, null);
    }

    // the accent at 20 % alpha, the tonal background of the installed check
    private static int tonal(int accent) {
        return (accent & 0x00FFFFFF) | 0x33000000;
    }

    // top, left, right, bottom padding for the window insets (bars, cutout, keyboard)
    @SuppressWarnings("deprecation")
    private static int[] insetsOf(WindowInsets in) {
        if (Build.VERSION.SDK_INT >= 30) {
            Insets bars = in.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
            int ime = in.getInsets(WindowInsets.Type.ime()).bottom;
            return new int[]{bars.top, bars.left, bars.right, Math.max(bars.bottom, ime)};
        }
        return new int[]{in.getSystemWindowInsetTop(), in.getSystemWindowInsetLeft(),
                in.getSystemWindowInsetRight(), in.getSystemWindowInsetBottom()};
    }

    private static String readAll(InputStream in) throws java.io.IOException {
        ByteArrayOutputStream bo = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        int n;
        while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
        return bo.toString("UTF-8");
    }

    private void load() {
        try (InputStream in = getAssets().open("mapping.json")) {
            JSONArray arr = new JSONArray(readAll(in));
            PackageManager pm = getPackageManager();
            for (int k = 0; k < arr.length(); k++) {
                JSONObject o = arr.getJSONObject(k);
                Item it = new Item();
                it.label = o.optString("label");
                it.pkg = o.optString("package");
                it.drawable = o.optString("drawable");
                if (it.drawable.isEmpty() && o.has("calendar")) {
                    int day = java.util.Calendar.getInstance().get(java.util.Calendar.DAY_OF_MONTH);
                    it.drawable = o.optString("calendar") + day;
                }
                it.res = getResources().getIdentifier(it.drawable, "drawable", getPackageName());
                if (it.label.isEmpty() && !it.pkg.isEmpty()) {
                    try {
                        it.label = pm.getApplicationLabel(pm.getApplicationInfo(it.pkg, 0)).toString();
                    } catch (Exception e) {
                        it.label = it.pkg;
                    }
                }
                try {
                    pm.getPackageInfo(it.pkg, 0);
                    it.installed = !it.pkg.isEmpty();
                } catch (Exception e) {
                    it.installed = false;
                }
                all.add(it);
            }
        } catch (Exception ignored) {
            // empty pack
        }
    }

    /** Search, clear and check glyphs drawn in code, so the pack needs no extra drawable resource. */
    static final class Glyph extends Drawable {
        static final int SEARCH = 0, CLEAR = 1, CHECK = 2;
        private final int kind, size;
        private final Paint stroke = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);

        // tint is the disc behind a CHECK glyph; unused by the other kinds
        Glyph(int kind, int size, int color, int tint) {
            this.kind = kind;
            this.size = size;
            stroke.setColor(color);
            stroke.setStyle(Paint.Style.STROKE);
            stroke.setStrokeCap(Paint.Cap.ROUND);
            stroke.setStrokeWidth(size / 11f);
            fill.setColor(tint);
            fill.setStyle(Paint.Style.FILL);
        }

        @Override public void draw(Canvas c) {
            float s = size;
            if (kind == SEARCH) {
                float r = s * 0.30f, cx = s * 0.42f;
                c.drawCircle(cx, cx, r, stroke);
                c.drawLine(cx + r * 0.72f, cx + r * 0.72f, s * 0.84f, s * 0.84f, stroke);
            } else if (kind == CLEAR) {
                c.drawLine(s * 0.3f, s * 0.3f, s * 0.7f, s * 0.7f, stroke);
                c.drawLine(s * 0.7f, s * 0.3f, s * 0.3f, s * 0.7f, stroke);
            } else {
                c.drawCircle(s / 2f, s / 2f, s / 2f, fill);
                c.drawLine(s * 0.30f, s * 0.52f, s * 0.45f, s * 0.67f, stroke);
                c.drawLine(s * 0.45f, s * 0.67f, s * 0.72f, s * 0.37f, stroke);
            }
        }

        @Override public int getIntrinsicWidth() { return size; }
        @Override public int getIntrinsicHeight() { return size; }
        @Override public void setAlpha(int a) { stroke.setAlpha(a); fill.setAlpha(a); }
        @Override public void setColorFilter(android.graphics.ColorFilter f) { stroke.setColorFilter(f); fill.setColorFilter(f); }
        @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
    }
}
