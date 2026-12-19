// Help for each chart card: what its values mean and how to read them.
//
// A card opts in with data-help="<key>" in index.html; setupChartHelp() gives
// it a "?" button (left of the full-screen button) that opens the popup.
// test/js/help.test.mjs keeps the keys in index.html and in HELP in step, so a
// new chart cannot ship without its help.
//
// Entry fields: `what` is a paragraph, `read` and `note` are lists of points.
// The text is Japanese, like the rest of the dashboard's own UI text (the
// full-screen button, its hint); only the advice UI follows the JA / EN toggle.

export const HELP = {
  scores: {
    title: "Readiness / Sleep / Activity Scores",
    what: "Oura が毎日つける 0〜100 の 3 つのスコアです。Readiness は体の回復度（前夜の睡眠・HRV・安静時心拍・体温・直近の活動から）、Sleep は前夜の睡眠の量と質、Activity はその日の活動量の目標達成度を表します。",
    read: [
      "実線が毎日のスコア、同じ色の破線が直近 7 日の平均です。日々の波に惑わされず、傾向を見るには破線を追います。",
      "目安は 85 以上が良好、70〜84 が良い、70 未満は要注意です。",
      "Readiness が続けて下がるときは、Readiness Contributors でどの要素が足を引っ張っているかを確認します。",
    ],
    note: ["凡例をクリックすると、その系列と平均線がまとめて非表示になります。"],
  },
  "readiness-contributors": {
    title: "Readiness Contributors",
    what: "Readiness スコアを構成する要素ごとの 0〜100 のスコアを、日ごとのマスで並べたヒートマップです。",
    read: [
      "行は要素（Resting HR、HRV balance、Body temperature、Recovery index、Previous night、Sleep balance、Sleep regularity、Previous day activity、Activity balance）、列は日付です。",
      "マスの色が濃い（スコアが高い）ほど、その日はその要素が Readiness を押し上げています。薄い要素が Readiness を下げた原因です。",
      "マスをポイントするかタップすると、日付と値がグリッドの下に出ます。",
    ],
    note: ["Balance 系の要素は、直近の数日〜数週間と比べた釣り合いを表します。1 日だけの値ではありません。"],
  },
  "sleep-contributors": {
    title: "Sleep Contributors",
    what: "Sleep スコアを構成する要素ごとの 0〜100 のスコアを、日ごとのマスで並べたヒートマップです。",
    read: [
      "行は要素（Total sleep、Efficiency、Restfulness、REM sleep、Deep sleep、Latency、Timing）、列は日付です。",
      "Total sleep は睡眠時間、Efficiency は寝床にいた時間のうち眠れていた割合、Restfulness は寝返りや中途覚醒の少なさ、Latency は寝つくまでの時間、Timing は就寝・起床時刻が体内時計に合っているかです。",
      "スコアが低い要素が、その夜の Sleep スコアを下げた原因です。",
    ],
  },
  "sleep-restfulness-efficiency": {
    title: "Sleep Restfulness, Efficiency & Balance",
    what: "睡眠の「質」に関わる 3 つの要素の推移です。Restfulness（睡眠中の落ち着き）と Efficiency（寝床にいた時間に対する睡眠時間の割合）は Sleep スコアの要素、Sleep Balance は Readiness スコアの要素です。",
    read: [
      "いずれも 0〜100 のスコアで、高いほど良好です。",
      "Restfulness が低い日は、寝返りや中途覚醒が多かったことを示します。Efficiency が低い日は、寝つくまでか夜中に起きていた時間が長かったことを示します。",
      "Sleep Balance は、直近 2 週間ほどの睡眠時間が長期の平均に対して足りているかを表します。下がり続けるときは睡眠不足が積み重なっています。",
    ],
  },
  "sleep-stages": {
    title: "Sleep Stages",
    what: "1 晩の睡眠段階（Deep・Light・REM・Awake）を 5 分刻みで描いた睡眠図（ヒプノグラム）です。",
    read: [
      "段の高さが睡眠の深さで、下ほど深い睡眠（Deep）、上が覚醒（Awake）です。",
      "Deep は体の回復、REM は記憶の整理や気分に関わるとされます。Deep は夜の前半、REM は後半に多く出るのが普通です。",
      "‹ › で前後の夜に移動できます。その日に睡眠が複数ある（昼寝がある）ときは、タブで選べます。",
      "心拍や HRV の線が重なるときは、睡眠段階との関係を見られます。",
    ],
    note: ["睡眠段階は手首ではなく指のリングの推定です。数%の誤差があります。日ごとの段階別の合計（Sleep Stage Duration）は別の集計値のため、わずかに異なることがあります。"],
  },
  "sleep-stage-duration": {
    title: "Sleep Stage Duration",
    what: "日ごとの睡眠段階別の時間を積み上げたバーです。バー全体の高さは寝床にいた時間（Time in bed）です。",
    read: [
      "Deep・Light・REM の合計が実際に眠れていた時間で、Awake はバーの残りです。",
      "横線は、選択範囲の平均睡眠時間（Awake を除く）です。この線より低い日は、普段より短い睡眠でした。",
      "バーが高いのに睡眠時間が短い日は、寝床で起きていた時間が長かったことを示します。",
    ],
    note: ["昼寝のうち Oura がスコアに数えるものは、その日のバーに加算されます。"],
  },
  "bedtime-wake": {
    title: "Bedtime / Wake",
    what: "日ごとの就寝時刻と起床時刻を、帯（メインの睡眠）で描いたものです。昼寝は別のマークで示します。",
    read: [
      "帯の左端が就寝、右端が起床です。縦に並んだ帯がそろっているほど、生活リズムが規則的です。",
      "平日と休日で帯がずれる場合は、「社会的時差ボケ」が起きています。Scores by Weekday と合わせて見ると影響が分かります。",
    ],
    note: ["時刻は記録された現地時間のままです。海外で寝た夜も、その土地の時刻で表示されます。"],
  },
  "sleep-debt": {
    title: "Sleep Debt / Regularity",
    what: "睡眠負債と、就寝・起床時刻のばらつきの推移です。",
    read: [
      "睡眠負債は、直近 14 日間で、1 晩の目標睡眠時間（見出しの target で変更可）に足りなかった時間の合計です。上がるほど睡眠不足が積み重なっています。",
      "就寝・起床時刻のばらつきは、直近 7 日・14 日の標準偏差（SD）です。値が小さいほど規則的で、大きいほど日によって時刻がバラバラです。",
      "睡眠負債が増えている間は、1 日長く寝ただけでは返しきれません。数日かけて少しずつ増やすのが現実的です。",
    ],
    note: ["夜の記録がない日（リングを外した日など）は、短い睡眠としては数えず除外します。"],
  },
  "nightly-vitals": {
    title: "Nightly HRV & Heart Rate",
    what: "夜ごとの平均 HRV（心拍変動、ms）と、最低心拍数（bpm）です。メインの睡眠のみで、昼寝は含みません。",
    read: [
      "HRV は高いほど自律神経の回復が良好で、最低心拍数は低いほど体が休めています。",
      "HRV が下がって最低心拍数が上がる動きは、疲労・ストレス・飲酒・体調不良の典型的なサインです。逆の動きは回復が進んでいることを示します。",
      "破線は直近 7 日の平均です。HRV は個人差が大きいので、他人ではなく自分の平均との比較で見ます。",
      "背景が色付きの日は「いつもと違う日」です。HRV・最低心拍・体温・呼吸数のうち 2 つ以上が、直前 28 日の平均から 1.5 SD 以上、悪い方向に外れています。",
    ],
    note: ["医療的な判断ではなく、体調がいつもと違う可能性を知らせる目安です。"],
  },
  "bedtime-score": {
    title: "Bedtime vs Sleep Score",
    what: "就寝時刻（横軸）と Sleep スコア（縦軸）の関係を、夜ごとの散布図にしたものです。表示期間に関わらず、過去 1 年（365 日）の夜を使います。",
    read: [
      "点が右下がりの帯を作るなら、遅く寝た夜ほどスコアが低い傾向があります。",
      "破線は傾向線（回帰直線）です。見出しの横の数値は相関の強さで、±1 に近いほど関係が強く、0 に近いほど関係がありません。",
    ],
    note: ["相関は因果を意味しません。"],
  },
  weekday: {
    title: "Scores by Weekday",
    what: "選択範囲のスコアが、全体の平均より曜日ごとにどれだけ高い・低いかを、棒で表したグラフです。",
    read: [
      "0 より上の棒の曜日は平均より高く、下の棒の曜日は平均より低いスコアになりがちです。",
      "見出しの横の数値は、週末の平均が平日の平均より何点高い（低い）かを示します（Weekend vs weekday）。",
    ],
    note: ["Sleep スコアは、その日の朝に確定する前夜の睡眠のスコアです。「日曜」は土曜の夜に寝た結果です。"],
  },
  "next-day": {
    title: "Next-Day Effects",
    what: "前日の行動や就寝時刻（原因、左のボタン）と、翌朝の状態（結果、右のボタン）の関係を散布図にしたものです。表示期間に関わらず、過去 1 年（365 日）の日を使います。",
    read: [
      "原因は歩数・中高強度の活動時間・高ストレス時間・就寝時刻、結果は Readiness・夜間 HRV・最低心拍から選べます。",
      "点が右上がり・右下がりの帯を作るなら、その行動が翌朝の状態と結びついています。",
      "見出しの横の数値は相関の強さで、±1 に近いほど関係が強くなります。",
    ],
    note: ["相関は因果を意味しません。ここで見えた傾向は、自分の生活で試して確かめます。"],
  },
  "events-timeline": {
    title: "Tags & Workouts",
    what: "Oura アプリに記録したタグ（飲酒・カフェインなど）、ワークアウト、セッション（瞑想など）を、日ごとにマスで並べた年表です。",
    read: [
      "行が出来事の種類、列が日付です。ワークアウトとセッションは、長いほどマスの色が濃くなり、1 時間で最も濃くなります。タグはあるかないかだけです。",
      "他のグラフで気になる日があるときは、その日に何をしたかをここで確認できます。",
      "マスをポイントするかタップすると、内容が下に表示されます。",
    ],
  },
  "tag-effects": {
    title: "The Morning After",
    what: "タグを付けた日の翌朝が、付けなかった日の翌朝と比べてどう違うかをまとめた表です。",
    read: [
      "各列は翌朝の指標（夜間 HRV・最低心拍・Readiness など）の平均で、±の値は「その他の日」と比べた差です。",
      "たとえば、飲酒タグの翌朝に HRV が下がり最低心拍が上がっているなら、飲酒が回復を妨げている可能性があります。",
      "データが少ない行は、平均がブレやすいので灰色で表示されます。",
    ],
    note: ["差は相関であって、因果とは限りません。回数が少ないうちは参考程度にしてください。"],
  },
  "workout-weeks": {
    title: "Workouts per Week",
    what: "週ごと（月曜〜日曜）のワークアウトの量を、種類別に積み上げたバーです。",
    read: [
      "見出しのボタンで、回数（Count）・時間（Time）・距離（Distance）・カロリー（Calories）を切り替えられます。",
      "量が急に増えた週の後に Readiness や HRV が下がっていれば、負荷が回復の範囲を超えている可能性があります。",
    ],
    note: ["種類は回数の多いものから選ばれます。デバイスが報告しなかった指標（距離など）は、週の枠だけが 0 で描かれます。"],
  },
  "workout-hr": {
    title: "Heart Rate during Workouts",
    what: "ワークアウト 1 回ごとの平均心拍数（bpm）を、種類別の点で表した散布図です。",
    read: [
      "同じ種類の運動を同じ強度で続けたとき、平均心拍が下がっていくなら、心肺機能が上がっているサインです。",
      "逆に、同じ運動で平均心拍が高くなっているときは、疲労や体調不良を疑います。",
    ],
    note: ["心拍の記録がないワークアウトは表示されません。"],
  },
  "workout-recovery": {
    title: "Recovery after Consecutive Workout Days",
    what: "ワークアウトを連続して何日続けたかで分け、その翌朝の状態（夜間 HRV・最低心拍・Readiness）の平均を比べた表です。",
    read: [
      "行は、前日までに運動した連続日数（休養日・1 日・2 日・3 日以上）です。",
      "連続日数が増えるほど HRV や Readiness が下がるなら、休養日を入れる間隔の目安になります。",
      "Warnings の列は、その翌朝のうち「いつもと違う日」だった日数です（Nightly HRV & Heart Rate の背景色と同じ基準）。",
    ],
    note: ["翌朝のデータが 3 日未満の行は、平均がブレやすいので灰色で表示されます。"],
  },
  stress: {
    title: "Stress vs Recovery (high minutes)",
    what: "日中のストレスと回復の時間（分）です。軸より上が「高ストレス」の時間、下が「高回復」の時間です。",
    read: [
      "高ストレスは、心拍が高く HRV が低いなど、体が緊張している状態の時間です。高回復は、安静で落ち着いている時間です。",
      "背景の色は Oura の日ごとのまとめで、オレンジが「stressful（ストレスの多い日）」、青が「restored（回復できた日）」です。色が付かない日は「normal」です。",
      "高ストレスの時間が長く、高回復が短い日が続くなら、休息を意識して入れる必要があります。",
    ],
    note: ["背景色だけでなく、日にポイントしたときのツールチップでも分かります。"],
  },
  spo2: {
    title: "SpO2 / Breathing Disturbance",
    what: "睡眠中の血中酸素飽和度（SpO2、%）の平均と、呼吸障害指数（Breathing Disturbance Index）です。",
    read: [
      "SpO2 は通常 95% 以上が目安です。夜間の平均が低い日が続くときは、睡眠中の呼吸に問題がある可能性があります。",
      "呼吸障害指数は、睡眠中の呼吸の乱れの多さの指標で、小さいほど安定しています。",
    ],
    note: ["Oura の値は参考値で、睡眠時無呼吸などの診断ではありません。気になる場合は医療機関に相談してください。"],
  },
  steps: {
    title: "Daily Steps",
    what: "1 日の歩数です。",
    read: [
      "棒が日ごとの歩数で、破線は直近 7 日の平均です。",
      "横線は目標の 8,000 歩です。",
    ],
    note: ["目標線はこのダッシュボード側の固定値で、Oura アプリの目標設定とは別です。"],
  },
  temp: {
    title: "Body Temperature Deviation (°C)",
    what: "あなたの平常の体温から、その夜の皮膚温がどれだけずれたか（℃）です。体温そのものではなく、自分の基準値との差です。",
    read: [
      "0 が平常、プラスは高め、マイナスは低めです。±0.5℃ ほどの範囲は普通のゆらぎです。",
      "高めの日が続くときは、感染症の初期、飲酒、強い疲労のほか、女性では月経周期（黄体期）の影響があります。",
      "背景が色付きの日は「いつもと違う日」です（Nightly HRV & Heart Rate と同じ基準）。",
    ],
  },
  "activity-breakdown": {
    title: "Activity by Intensity / Sedentary Time",
    what: "1 日の活動時間を強度別（Low・Medium・High）に積み上げたバーと、座りがちな時間（Sedentary）の線です。",
    read: [
      "Medium と High は、息が弾む程度以上の運動です。Low は、立っての家事や散歩のような軽い動きです。",
      "Sedentary の線は、1 日のうち座ったり寝転んだりしている時間（時間単位）です。破線は直近 7 日の平均です。",
      "印は、長く動かなかったときに Oura が出した「活動なしの警告」があった日です。",
    ],
  },
  "activity-rhythm": {
    title: "Daily Activity Rhythm",
    what: "1 日の中で、いつ動いて、いつ座っているかを、30 分ごとのマスで並べたヒートマップです。",
    read: [
      "行が日付、列が時刻で、左端が 4:00（Oura の 1 日の始まり）です。",
      "色は、rest（安静）・sedentary（座位）・light（軽い活動）・medium / high（中高強度）・not worn（リングを外していた）の区別を示します。10 分以上の中高強度の活動があれば、その 30 分は medium / high になります。",
      "いつも長時間座ったままの時間帯や、運動の習慣がある時間帯が見えます。",
    ],
    note: ["リングを長時間外した日は、活動スコアが低くても、活動が少なかったとは限りません。その日は注記が出ます。"],
  },
  hr: {
    title: "Heart Rate",
    what: "リングが測った心拍数（bpm）の推移です。",
    read: [
      "7d は直近 7 日、1d は 1 日分です。1d では ‹ › で前後の日に移動できます。",
      "夜間に最も低くなる値が、Nightly HRV & Heart Rate の最低心拍数です。",
      "運動や緊張、カフェインで上がり、安静にすると下がります。",
    ],
  },
  resilience: {
    title: "Resilience",
    what: "ストレスにどれだけ耐え、回復できているかを表す Oura の指標です。3 つの要素（Sleep recovery、Daytime recovery、Stress）を、約 2 週間にわたって平滑化した 0〜100 のスコアで示します。",
    read: [
      "青の太線は Sleep recovery で、夜の睡眠中の回復（HRV・安静時心拍・睡眠）が、直近の負荷に対して足りているかを表します。レベルは主にこれに連動します。",
      "Daytime recovery は日中の回復、Stress（破線）は日中のストレス負荷で、他の 2 つとは逆に高いほど負荷が大きいことを示します。",
      "背景の色は Oura の判定レベルです。濃いオレンジが limited、薄いオレンジが adequate、無色が solid、薄い青が strong、濃い青が exceptional で、オレンジ側ほど弱く、青側ほど強い状態です。",
      "Sleep recovery が下がる場合は、Stress が上がっているのか（負荷の増加）、Stress は横ばいなのか（回復力の低下）を見分けます。",
    ],
    note: [
      "約 2 週間の平均のため、1 日の出来事ではなく、ここ 1〜2 週間の傾向が反映されます。",
      "背景は色だけでなく、日にポイントしたときの表示でもレベルが分かります。",
    ],
  },
  cardio: {
    title: "Cardiovascular Age",
    what: "Oura が脈波などから推定する血管年齢（Vascular Age）です。同年代の平均と比べて、血管がどれだけ若い（老けている）かを示します。",
    read: [
      "実年齢より低ければ、血管の柔軟性が年齢の割に良好という意味です。",
      "短期間では大きく動かず、数週間〜数か月かけて変化する指標です。",
    ],
    note: ["推定値です。診断や治療の判断には使えません。"],
  },
  vo2: {
    title: "VO2 Max",
    what: "最大酸素摂取量（ml/kg/分）の推定値です。心肺持久力の指標で、高いほど持久力が高いことを示します。",
    read: [
      "Oura は VO2 Max をたまにしか測定しないため、選択範囲に点が数個しかない、または無いことがあります。",
      "見出しの横に最新の測定値と日付が出ます。範囲より古い測定でも表示されます。",
      "有酸素運動を続けると、数か月かけて上がります。",
    ],
  },
  monthly: {
    title: "Monthly Averages",
    what: "全期間の履歴を月ごとの平均にして、長期の傾向を見るグラフです。選択した期間には左右されません。",
    read: [
      "見出しのボタンで、Scores・HRV / HR・Steps・Stress を切り替えられます。",
      "季節の変化、生活の変化（引っ越し、仕事の繁忙期、運動習慣の開始など）が、何か月かの単位で数値にどう出たかを見るのに向いています。",
    ],
  },
};

const HELP_KEY_ATTR = "data-help";

// --- Popup ---

let overlay = null;
let opener = null;

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text != null) node.textContent = text;
  return node;
}

function section(heading, content) {
  const wrap = el("div", "help-section");
  wrap.append(el("h3", "help-heading", heading), content);
  return wrap;
}

function list(items) {
  const ul = el("ul", "help-list");
  for (const item of items) ul.append(el("li", null, item));
  return ul;
}

function buildOverlay() {
  const node = el("div", "advice-overlay help-overlay hidden");
  node.setAttribute("role", "dialog");
  node.setAttribute("aria-modal", "true");
  node.setAttribute("aria-labelledby", "help-title");
  node.lang = "ja";
  const modal = el("div", "advice-modal help-modal");
  const header = el("div", "advice-modal-header");
  const title = el("span", "advice-modal-title");
  title.id = "help-title";
  const close = el("button", "advice-close-btn");
  close.type = "button";
  close.textContent = "×";
  close.setAttribute("aria-label", "閉じる");
  header.append(title, close);
  modal.append(header, el("div", "help-body"));
  node.append(modal);
  node.addEventListener("click", (e) => { if (e.target === node || e.target === close) closeHelp(); });
  node.addEventListener("keydown", trapTab);
  return node;
}

// Keeps Tab inside the popup, which is modal.
function trapTab(e) {
  if (e.key !== "Tab") return;
  const focusable = [...overlay.querySelectorAll("button, [href], [tabindex]:not([tabindex='-1'])")];
  if (focusable.length === 0) return;
  const first = focusable[0];
  const last = focusable[focusable.length - 1];
  if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
  else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
}

// The popup sits in <body>, but an element in browser full screen only shows
// its own subtree, so while a card is full screen the popup goes inside it.
function place() {
  if (!overlay) return;
  const host = document.fullscreenElement ?? document.body;
  if (overlay.parentNode !== host) host.append(overlay);
}

export function openHelp(key, trigger = null) {
  const entry = HELP[key];
  if (!entry) return;
  overlay ??= buildOverlay();
  opener = trigger;
  overlay.querySelector("#help-title").textContent = entry.title;
  const body = overlay.querySelector(".help-body");
  body.replaceChildren(section("何の値か", el("p", "help-text", entry.what)),
    section("読み方", list(entry.read)));
  if (entry.note?.length) body.append(section("注意", list(entry.note)));
  body.scrollTop = 0;
  place();
  overlay.classList.remove("hidden");
  overlay.querySelector(".advice-close-btn").focus();
}

export function closeHelp() {
  if (!overlay || overlay.classList.contains("hidden")) return;
  overlay.classList.add("hidden");
  opener?.focus();
  opener = null;
}

export const helpIsOpen = () => overlay != null && !overlay.classList.contains("hidden");

// Adds the "?" button to every card that names a help entry.
export function setupChartHelp() {
  for (const card of document.querySelectorAll(`.chart-card[${HELP_KEY_ATTR}]`)) {
    const key = card.getAttribute(HELP_KEY_ATTR);
    if (!HELP[key]) continue;
    const btn = el("button", "chart-help-btn", "?");
    btn.type = "button";
    btn.setAttribute("aria-label", `${HELP[key].title} の説明`);
    btn.setAttribute("aria-haspopup", "dialog");
    btn.addEventListener("click", () => openHelp(key, btn));
    card.append(btn);
  }
  // Capture phase, so Escape closes the popup alone and not the full-screen
  // card behind it (main.js listens on the document too).
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && helpIsOpen()) {
      e.stopImmediatePropagation();
      closeHelp();
    }
  }, true);
  document.addEventListener("fullscreenchange", place);
}
