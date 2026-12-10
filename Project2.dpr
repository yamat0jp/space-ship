program SpaceBattleship;

{$APPTYPE GUI}

uses
  SysUtils, Classes, Math, Generics.Collections,
  CastleWindow, CastleViewport, CastleScene, CastleControls,
  CastleCameras, CastleVectors, CastleColors, CastleKeysMouse,
  CastleUIControls, CastleTransform, CastleQuaternions;

type
  TLaserBolt = class
    Transform: TCastleBox;
    Velocity: TVector3;
    LifeTime: Single;
  end;

  TSpaceSimView = class(TCastleView)
  private
    FViewport: TCastleViewport;
    FShipRoot: TCastleTransform;
    FEngineGlow: TCastleBox;
    FAsteroids: TObjectList<TCastleSphere>;
    FLasers: TObjectList<TLaserBolt>;
    FHudLabel: TCastleLabel;

    { 戦艦の物理・姿勢状態 }
    FShipQuat: TQuaternion;
    FVelocity: TVector3;
    FAngularVel: TVector3;   // 現在の角速度 (rad/s) X: Pitch, Y: Yaw, Z: Roll
    FTargetThrottle: Single; // スロットル指令値 0.0 .. 1.0
    FActualThrottle: Single; // 実際のエンジン出力 0.0 .. 1.0
    FScore: Integer;

    { カメラ遅延用 }
    FCamPos: TVector3;
    FCamDir: TVector3;
    FCamUp: TVector3;

    procedure BuildBattleship;
    procedure SpawnAsteroids(const Count: Integer);
    procedure FireLaser;
    procedure UpdateShipPhysics(const SecondsPassed: Single);
    procedure UpdateCamera(const SecondsPassed: Single);
    procedure UpdateLasers(const SecondsPassed: Single);
    function CalcDriftAngleDeg: Single;
  public
    procedure Start; override;
    procedure Stop; override;
    procedure Update(const SecondsPassed: Single; var HandleInput: Boolean); override;
    function Press(const Event: TInputPressRelease): Boolean; override;
  end;

procedure TSpaceSimView.Start;
var
  SunLight: TCastleDirectionalLight;
begin
  inherited;
  FAsteroids := TObjectList<TCastleSphere>.Create(False);
  FLasers := TObjectList<TLaserBolt>.Create(True);

  FShipQuat := QuatFromAxisAngle(Vector3(0, 1, 0), 0);
  FVelocity := TVector3.Zero;
  FAngularVel := TVector3.Zero;
  FTargetThrottle := 0.0;
  FActualThrottle := 0.0;
  FScore := 0;

  { 1. 3Dビューポート }
  FViewport := TCastleViewport.Create(FreeAtStop);
  FViewport.FullSize := True;
  FViewport.BackgroundColor := HexToColor('050811');
  InsertFront(FViewport);

  { 2. 恒星光 }
  SunLight := TCastleDirectionalLight.Create(FreeAtStop);
  SunLight.Direction := Vector3(-1.0, -0.8, -0.6);
  SunLight.Color := Vector3(1.0, 0.96, 0.9);
  SunLight.Intensity := 1.4;
  FViewport.Items.Add(SunLight);

  { 3. 巨大戦艦と小惑星フィールドの構築 }
  BuildBattleship;
  SpawnAsteroids(60);

  { カメラ初期位置 }
  FCamPos := Vector3(0, 7.5, 24.0);
  FCamDir := Vector3(0, 0, -1);
  FCamUp := Vector3(0, 1, 0);

  { 4. 操縦席HUD }
  FHudLabel := TCastleLabel.Create(FreeAtStop);
  FHudLabel.Color := HexToColor('88C0D0');
  FHudLabel.Anchor(hpLeft, 16);
  FHudLabel.Anchor(vpTop, -16);
  InsertFront(FHudLabel);
end;

procedure TSpaceSimView.Stop;
begin
  FreeAndNil(FLasers);
  FreeAndNil(FAsteroids);
  inherited;
end;

procedure TSpaceSimView.BuildBattleship;
var
  Hull, Bow, Bridge, Wing, SubWing, Turret1, Turret2: TCastleBox;
begin
  FShipRoot := TCastleTransform.Create(FreeAtStop);
  FShipRoot.Translation := Vector3(0, 0, 0);
  FViewport.Items.Add(FShipRoot);

  { 主船体（全長14m級に大型化） }
  Hull := TCastleBox.Create(FreeAtStop);
  Hull.Size := Vector3(2.8, 1.8, 12.0);
  Hull.Color := HexToColor('4C566A');
  FShipRoot.Add(Hull);

  { 艦首装甲ブロック }
  Bow := TCastleBox.Create(FreeAtStop);
  Bow.Size := Vector3(2.0, 1.3, 3.0);
  Bow.Translation := Vector3(0, -0.1, -6.8);
  Bow.Color := HexToColor('434C5E');
  FShipRoot.Add(Bow);

  { 大型艦橋 }
  Bridge := TCastleBox.Create(FreeAtStop);
  Bridge.Size := Vector3(1.4, 1.5, 2.8);
  Bridge.Translation := Vector3(0, 1.4, 2.0);
  Bridge.Color := HexToColor('D8DEE9');
  FShipRoot.Add(Bridge);

  { 後部メインスタビライザー }
  Wing := TCastleBox.Create(FreeAtStop);
  Wing.Size := Vector3(7.6, 0.3, 3.2);
  Wing.Translation := Vector3(0, 0.0, 3.6);
  Wing.Color := HexToColor('3B4252');
  FShipRoot.Add(Wing);

  { 垂直尾翼 }
  SubWing := TCastleBox.Create(FreeAtStop);
  SubWing.Size := Vector3(0.3, 3.4, 2.6);
  SubWing.Translation := Vector3(0, 0.6, 4.2);
  SubWing.Color := HexToColor('3B4252');
  FShipRoot.Add(SubWing);

  { 第1・第2主砲ターレット }
  Turret1 := TCastleBox.Create(FreeAtStop);
  Turret1.Size := Vector3(1.0, 0.6, 1.8);
  Turret1.Translation := Vector3(0, 1.1, -4.2);
  Turret1.Color := HexToColor('81A1C1');
  FShipRoot.Add(Turret1);

  Turret2 := TCastleBox.Create(FreeAtStop);
  Turret2.Size := Vector3(1.1, 0.65, 1.8);
  Turret2.Translation := Vector3(0, 1.3, -1.6);
  Turret2.Color := HexToColor('81A1C1');
  FShipRoot.Add(Turret2);

  { 艦尾大型エンジンノズル }
  FEngineGlow := TCastleBox.Create(FreeAtStop);
  FEngineGlow.Size := Vector3(1.9, 1.1, 0.5);
  FEngineGlow.Translation := Vector3(0, 0, 6.1);
  FEngineGlow.Color := HexToColor('5E81AC');
  FShipRoot.Add(FEngineGlow);
end;

procedure TSpaceSimView.SpawnAsteroids(const Count: Integer);
var
  I: Integer;
  Rock: TCastleSphere;
begin
  for I := 1 to Count do
  begin
    Rock := TCastleSphere.Create(FreeAtStop);
    Rock.Radius := 2.0 + Random * 4.5;
    Rock.Translation := Vector3(
      (Random - 0.5) * 320.0,
      (Random - 0.5) * 200.0,
      -40.0 - Random * 320.0
    );
    Rock.Color := HexToColor('6E6A6F');
    FViewport.Items.Add(Rock);
    FAsteroids.Add(Rock);
  end;
end;

procedure TSpaceSimView.FireLaser;
var
  Bolt: TLaserBolt;
  ForwardDir, MuzzlePos: TVector3;
begin
  ForwardDir := FShipQuat.Rotate(Vector3(0, 0, -1));
  MuzzlePos := FShipRoot.Translation + ForwardDir * 8.5 +
               FShipQuat.Rotate(Vector3(0, 1.0, 0));

  Bolt := TLaserBolt.Create;
  Bolt.Transform := TCastleBox.Create(FreeAtStop);
  Bolt.Transform.Size := Vector3(0.24, 0.24, 4.0);
  Bolt.Transform.Translation := MuzzlePos;
  Bolt.Transform.Rotation := FShipRoot.Rotation;
  Bolt.Transform.Color := HexToColor('88C0D0');

  Bolt.Velocity := FVelocity + ForwardDir * 150.0;
  Bolt.LifeTime := 2.8;

  FViewport.Items.Add(Bolt.Transform);
  FLasers.Add(Bolt);
end;

procedure TSpaceSimView.UpdateShipPhysics(const SecondsPassed: Single);
const
  MaxThrustAccel   = 11.0; // 巨艦のため加速は緩やか
  EngineSpoolRate  = 0.45; // エンジン出力が指令値に追いつく速さ
  MaxTurnRate      = 0.36; // 最大回頭速度 (rad/s ≒ 約20度/秒)
  AngularSpinUp    = 0.55; // 舵を入れてから回り始める重さ（低いほど鈍い）
  AngularDamping   = 0.38; // キーを離してから回頭が止まるまでの減衰（低いほど回り続ける）
  SpaceDrag        = 0.035;// 空間慣性（低いほど横滑りドリフトが長く残る）
var
  InputDir: TVector3;
  TargetAngVel: TVector3;
  ResponseRate: Single;
  DeltaQuat: TQuaternion;
  ForwardDir: TVector3;
  Axis: TVector3;
  Angle: Single;
begin
  { スロットル指令値操作 (W / S) }
  if Container.Pressed[keyW] then
    FTargetThrottle := Min(1.0, FTargetThrottle + SecondsPassed * 0.4);
  if Container.Pressed[keyS] then
    FTargetThrottle := Max(0.0, FTargetThrottle - SecondsPassed * 0.4);

  { 実エンジン出力は指令値へ遅れて追従 }
  FActualThrottle := FActualThrottle +
    (FTargetThrottle - FActualThrottle) * Min(1.0, SecondsPassed * EngineSpoolRate);

  { 姿勢制御入力 }
  InputDir := TVector3.Zero;
  if Container.Pressed[keyArrowUp] then
    InputDir.X := -1.0;
  if Container.Pressed[keyArrowDown] then
    InputDir.X := 1.0;
  if Container.Pressed[keyArrowLeft] then
    InputDir.Y := 1.0;
  if Container.Pressed[keyArrowRight] then
    InputDir.Y := -1.0;
  if Container.Pressed[keyQ] then
    InputDir.Z := 1.2;
  if Container.Pressed[keyE] then
    InputDir.Z := -1.2;

  TargetAngVel := InputDir * MaxTurnRate;

  { 入力中(AngularSpinUp)と無入力中(AngularDamping)で応答速度を分け、巨艦の慣性を表現 }
  if not InputDir.IsZero then
    ResponseRate := AngularSpinUp
  else
    ResponseRate := AngularDamping;

  FAngularVel := Lerp(Min(1.0, SecondsPassed * ResponseRate), FAngularVel, TargetAngVel);

  { クォータニオンにローカル角速度を適用 }
  if not FAngularVel.IsZero then
  begin
    DeltaQuat :=
      QuatFromAxisAngle(Vector3(1, 0, 0), FAngularVel.X * SecondsPassed) *
      QuatFromAxisAngle(Vector3(0, 1, 0), FAngularVel.Y * SecondsPassed) *
      QuatFromAxisAngle(Vector3(0, 0, 1), FAngularVel.Z * SecondsPassed);
    FShipQuat := (FShipQuat * DeltaQuat).Normalize;
  end;

  FShipQuat.ToAxisAngle(Axis, Angle);
  FShipRoot.Rotation := Vector4(Axis, Angle);

  { 艦首方向への推力と強い慣性移動 }
  ForwardDir := FShipQuat.Rotate(Vector3(0, 0, -1));
  FVelocity := FVelocity + ForwardDir * (FActualThrottle * MaxThrustAccel * SecondsPassed);
  FVelocity := FVelocity * Max(0.0, 1.0 - SpaceDrag * SecondsPassed);

  FShipRoot.Translation := FShipRoot.Translation + FVelocity * SecondsPassed;

  { 実出力に応じたエンジン発光 }
  FEngineGlow.Color := Vector4(
    0.2 + FActualThrottle * 0.4,
    0.5 + FActualThrottle * 0.5,
    0.9 + FActualThrottle * 0.1,
    1.0
  );
end;

procedure TSpaceSimView.UpdateCamera(const SecondsPassed: Single);
const
  CameraLag = 3.2; // カメラの追従遅れ（低いほど回頭時に艦体が画面内で大きく傾く）
var
  ForwardDir, UpDir, DesiredCamPos: TVector3;
  LerpFactor: Single;
begin
  ForwardDir := FShipQuat.Rotate(Vector3(0, 0, -1));
  UpDir := FShipQuat.Rotate(Vector3(0, 1, 0));

  DesiredCamPos := FShipRoot.Translation - ForwardDir * 24.0 + UpDir * 7.2;

  LerpFactor := Min(1.0, SecondsPassed * CameraLag);
  FCamPos := Lerp(LerpFactor, FCamPos, DesiredCamPos);
  FCamDir := Lerp(LerpFactor, FCamDir, ForwardDir).Normalize;
  FCamUp := Lerp(LerpFactor, FCamUp, UpDir).Normalize;

  FViewport.Camera.SetView(FCamPos, FCamDir, FCamUp);
end;

procedure TSpaceSimView.UpdateLasers(const SecondsPassed: Single);
var
  I, J: Integer;
  Bolt: TLaserBolt;
  Rock: TCastleSphere;
  Hit: Boolean;
begin
  for I := FLasers.Count - 1 downto 0 do
  begin
    Bolt := FLasers[I];
    Bolt.LifeTime := Bolt.LifeTime - SecondsPassed;
    Bolt.Transform.Translation := Bolt.Transform.Translation + Bolt.Velocity * SecondsPassed;

    Hit := False;
    for J := FAsteroids.Count - 1 downto 0 do
    begin
      Rock := FAsteroids[J];
      if PointsDistance(Bolt.Transform.Translation, Rock.Translation) <= Rock.Radius + 1.0 then
      begin
        Rock.Translation := FShipRoot.Translation + Vector3(
          (Random - 0.5) * 300.0,
          (Random - 0.5) * 180.0,
          -150.0 - Random * 200.0
        );
        Inc(FScore, 100);
        Hit := True;
        Break;
      end;
    end;

    if Hit or (Bolt.LifeTime <= 0) then
    begin
      FViewport.Items.Remove(Bolt.Transform);
      Bolt.Transform.Free;
      FLasers.Delete(I);
    end;
  end;
end;

function TSpaceSimView.CalcDriftAngleDeg: Single;
var
  Speed: Single;
  ForwardDir, VelDir: TVector3;
  Dot: Single;
begin
  Speed := FVelocity.Length;
  if Speed < 0.5 then
    Exit(0.0);

  ForwardDir := FShipQuat.Rotate(Vector3(0, 0, -1)).Normalize;
  VelDir := FVelocity / Speed;
  Dot := ForwardDir.X * VelDir.X + ForwardDir.Y * VelDir.Y + ForwardDir.Z * VelDir.Z;
  Dot := EnsureRange(Dot, -1.0, 1.0);
  Result := RadToDeg(ArcCos(Dot));
end;

procedure TSpaceSimView.Update(const SecondsPassed: Single; var HandleInput: Boolean);
begin
  inherited;
  UpdateShipPhysics(SecondsPassed);
  UpdateCamera(SecondsPassed);
  UpdateLasers(SecondsPassed);

  FHudLabel.Caption := Format(
    'スロットル指令: %3.0f%% (実出力: %3.0f%%)  |  対空速度: %5.1f m/s (ドリフト角: %4.1f°)  |  スコア: %d'#10 +
    '回頭角速度 [Pitch: %+5.1f°/s  Yaw: %+5.1f°/s  Roll: %+5.1f°/s]  |  X:機関停止  Space:主砲',
    [
      FTargetThrottle * 100.0,
      FActualThrottle * 100.0,
      FVelocity.Length,
      CalcDriftAngleDeg,
      FScore,
      RadToDeg(FAngularVel.X),
      RadToDeg(FAngularVel.Y),
      RadToDeg(FAngularVel.Z)
    ]
  );
end;

function TSpaceSimView.Press(const Event: TInputPressRelease): Boolean;
begin
  Result := inherited;
  if Result then Exit;

  if Event.IsKey(keyX) then
  begin
    FTargetThrottle := 0.0;
    Exit(True);
  end;

  if Event.IsKey(keySpace) then
  begin
    FireLaser;
    Exit(True);
  end;
end;

var
  Window: TCastleWindow;
  SimView: TSpaceSimView;
begin
  Randomize;
  Window := TCastleWindow.Create(Application);
  Window.Caption := 'Castle Game Engine - Heavy Space Battleship Simulator';
  Window.Width := 1280;
  Window.Height := 720;

  SimView := TSpaceSimView.Create(Application);
  Window.Container.View := SimView;

  Window.OpenAndRun;
end.
