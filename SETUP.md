# Mac과 iPad 맞추기

계정과 비밀번호는 직접 만들고 직접 입력합니다. 한 번만 하면 됩니다.

## 1. Supabase 프로젝트 만들기

1. [supabase.com/dashboard](https://supabase.com/dashboard)에서 가입하고 **New project**를 누릅니다.
2. 리전은 **Northeast Asia (Seoul)** 로 고릅니다. 나중에 바꿀 수 없습니다.
3. 요금제는 Free로 시작해도 됩니다. PDF 보관 1GB, 파일 하나에 50MB까지입니다. 일주일쯤 쓰지 않으면 프로젝트가 멈추고, 대시보드에서 다시 켤 수 있습니다. 멈춘 동안에도 기기에 있는 자료는 그대로 읽고 쓸 수 있습니다.

## 2. 표와 PDF 보관함 만들기

1. 왼쪽 메뉴의 **SQL Editor**를 엽니다.
2. [supabase/schema.sql](supabase/schema.sql)의 내용을 전부 붙여 넣고 **Run**을 누릅니다.

> 2027년 1월 전에 설정했다면 같은 방법으로 한 번 더 실행합니다. iPad에서 AI 요약과 묻기를 쓰는 데 필요합니다. 저장된 자료는 그대로입니다.

## 3. 내 계정 하나만 만들기

1. **Authentication → Users → Add user**에서 새 사용자를 만들고 이메일과 비밀번호를 정합니다. 이메일 확인을 건너뛰는 선택(Auto Confirm)이 보이면 켭니다.
2. **Authentication → Sign In / Providers**에서 **Allow new users to sign up**을 끕니다. 이제 다른 사람은 가입할 수 없습니다.

## 4. Mac에서 로그인하기

1. 프로젝트 위쪽의 **Connect**를 눌러 프로젝트 주소와 `sb_publishable_…`로 시작하는 공개 키를 복사합니다. `sb_secret_…`로 시작하는 비밀 키는 쓰지 않습니다.
2. 앱에서 ⌘,로 설정을 열어 주소, 공개 키, 이메일, 비밀번호를 넣고 로그인합니다. 사이드바 아래에 ‘동기화됨’이 보이면 끝입니다.

## 5. iPad에서 열기

iPad에서 쓰려면 앱을 https 주소에 올려야 합니다. `.github/workflows/deploy.yml`이 GitHub Pages에 올립니다.

1. 저장소의 **Settings → Pages → Source**를 **GitHub Actions**로 바꿉니다. 무료 계정은 공개 저장소에서만 Pages를 쓸 수 있습니다. 올라가는 것은 앱 코드뿐이고, 논문과 메모는 들어가지 않습니다.
2. 원하면 **Settings → Secrets and variables → Actions → Variables**에 `VITE_SUPABASE_URL`과 `VITE_SUPABASE_KEY`를 넣습니다. 그러면 기기에서 이메일과 비밀번호만 적습니다.
3. iPad의 Safari로 주소를 열고 **공유 → 홈 화면에 추가**를 누릅니다. 홈 화면의 앱에서 로그인합니다. Safari와 홈 화면 앱은 자료를 따로 저장하므로 홈 화면 앱에서 로그인해야 합니다.
4. Mac에서도 같은 주소를 쓰면 두 기기가 늘 같은 판을 씁니다.
