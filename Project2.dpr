program YamatoBonusStage;

{$APPTYPE GUI}

uses
  SysUtils, Classes, Math, Generics.Collections,
  CastleWindow, CastleViewport, CastleScene, CastleControls,
  CastleCameras, CastleVectors, CastleColors, CastleKeysMouse,
  CastleUIControls, CastleTransform, CastleQuaternions;

type
  { 山を構成する細かい砂利パーティクル }
  TMountainParticle = class
    Box: TCastleBox;
    Pos: TVector3;
    Vel: TVector3;
    Radius: Single;
    Awake: Boolean;   // Trueになると重力・滑り演算が有効化
    Scored: Boolean;  // 得点カウント済みフラグ
    LifeTime: Single; // 地面に落ちた後の消滅タイマー
  end;

  { 三連装主砲塔 }
  TYamatoTurret = class
    Root: TCastleTransform;
    BarrelGroup: TCastleTransform;
    BaseZ: Single;
    RecoilOffset: Single;
  end;

  { 主砲ビーム弾 }
  TShockBeam = class
    Transform: TCastleBox;
    Velocity: TVector3;
    LifeTime: Single;
  end;

  { 波動砲の状態 }
  TWaveGunState = (wgsReady, wgsCharging, wgsFiring, wgsCooldown);

  TYamatoBonusView = class(TCastleView)
  private
    const
      GroundY = -80.0;
      MountainCenterZ = -55.0;
  private
    FViewport: TCastleViewport;
    FShipRoot: TCastleTransform;
    FEngineGlow: TCastleBox;
    FWaveCore: TCastleBox;
    FWaveBeam: TCastleBox;
    FWaveBeamOuter: TCastleBox;
    FMuzzleLight: TCastlePointLight;
    FGround: TCastleBox;

    { 山に刺さる棒（ポール） }
    FPoleRoot: TCastleTransform;
    FPoleBasePos: TVector3;
    FPoleVel: TVector3;
    FPoleTiltAngle: Single;
    FPoleTiltAxis: TVector3;
    FInitialPoleSupport: Integer;
    FCurrentPoleSupport: Integer;

    FTurrets: TObjectList<TYamatoTurret>;
    FMountain: TObjectList<TMountainParticle>;
    FBeams: TObjectList<TShockBeam>;
    FHudLabel: TCastleLabel;
    FCrosshairLabel: TCastleLabel;
    FResultLabel: TCastleLabel;

    { 艦体の物理・姿勢 }
    FShipQuat: TQuaternion;
    FVelocity: TVector3;
    FAngularVel: TVector3;
    FTargetThrottle: Single;
    FActualThrottle: Single;

    { ゲーム進行・スコア }
    FScore: Integer;
    FTotalParticles: Integer;
    FDestroyedCount: Integer;
    FGameOver: Boolean;
    FAvalancheCheckTimer: Single;

    { 主砲斉射制御 }
    FSalvoActive: Boolean;
    FSalvoTimer: Single;
    FNextTurretIndex: Integer;

    { 波動砲制御 }
    FWaveState: TWaveGunState;
    FWaveTimer: Single;
    FFlashIntensity: Single;
    FCamShake: Single;

    { カメラ遅延用 }
    FCamPos: TVector3;
    FCamDir: TVector3;
    FCamUp: TVector3;

    procedure BuildGround;
    procedure BuildYamato;
    function CreateTripleTurret(const Pos: TVector3; const AftFacing: Boolean): TYamatoTurret;
    procedure BuildBonusMountainAndPole;
    procedure ClearMountain;
    function CountPoleSupportParticles: Integer;

    procedure StartSalvo;
    procedure FireTurret(const Turret: TYamatoTurret);
    procedure StartWaveGun;

    procedure UpdateShipPhysics(const SecondsPassed: Single);
    procedure UpdateWeapons(const SecondsPassed: Single);
    procedure UpdateWaveGun(const SecondsPassed: Single);
    procedure UpdateMountainAndPolePhysics(const SecondsPassed: Single);
    procedure TriggerAvalancheSupportCheck;
    procedure UpdateBeams(const SecondsPassed: Single);
    procedure UpdateCamera(const SecondsPassed: Single);

    procedure BlastParticlesAlongRay(const RayStart, RayDir: TVector3;
      const MaxDist, BeamRadius, BlastForce: Single; const SecondsPassed: Single);
  public
    procedure Start; override;
    procedure Stop; override;
    procedure Update(const SecondsPassed: Single; var HandleInput: Boolean); override;
    function Press(const Event: TInputPressRelease): Boolean; override;
  end;

procedure TYamatoBonusView.Start;
var
  SunLight, FillLight: TCastleDirectionalLight;
begin
  inherited;
  FTurrets := TObjectList<TYamatoTurret>.Create(True);
  FMountain := TObjectList<TMountainParticle>.Create(True);
  FBeams := TObjectList<TShockBeam>.Create(True);

  FShipQuat := QuatFromAxisAngle(Vector3(0, 1, 0), 0);
  FVelocity := TVector3.Zero;
  FAngularVel := TVector3.Zero;
  FTargetThrottle := 0.0;
  FActualThrottle := 0.0;
  FSalvoActive := False;
  FWaveState := wgsReady;
  FFlashIntensity := 0.0;
  FCamShake := 0.0;

  { 1. 3Dビューポート（明るい空） }
  FViewport := TCastleViewport.Create(FreeAtStop);
  FViewport.FullSize := True;
  FViewport.BackgroundColor := HexToColor('7EA6C9');
  InsertFront(FViewport);

  { 2. 太陽光と照り返し補助光 }
  SunLight := TCastleDirectionalLight.Create(FreeAtStop);
  SunLight.Direction := Vector3(-0.7, -1.0, -0.5);
  SunLight.Color := Vector3(1.0, 0.98, 0.95);
  SunLight.Intensity := 3.2;
  FViewport.Items.Add(SunLight);

  FillLight := TCastleDirectionalLight.Create(FreeAtStop);
  FillLight.Direction := Vector3(0.6, 0.9, 0.5);
  FillLight.Color := Vector3(0.85, 0.9, 1.0);
  FillLight.Intensity := 1.4;
  FViewport.Items.Add(FillLight);

  { 3. 地面・ヤマト・棒付き砂利山の構築 }
  BuildGround;
  BuildYamato;
  BuildBonusMountainAndPole;

  { 4. カメラ初期位置 }
  FCamPos := Vector3(0, GroundY + 34.0, 56.0);
  FCamDir := Vector3(0, 0, -1);
  FCamUp := Vector3(0, 1, 0);

  { 5. HUD・照準・結果表示 }
  FHudLabel := TCastleLabel.Create(FreeAtStop);
  FHudLabel.Color := HexToColor('1B2230');
  FHudLabel.Anchor(hpLeft, 16);
  FHudLabel.Anchor(vpTop, -16);
  InsertFront(FHudLabel);

  FCrosshairLabel := TCastleLabel.Create(FreeAtStop);
  FCrosshairLabel.Caption := '+';
  FCrosshairLabel.Color := HexToColor('E53E3E');
  FCrosshairLabel.Anchor(hpMiddle, 0);
  FCrosshairLabel.Anchor(vpMiddle, 0);
  InsertFront(FCrosshairLabel);

  FResultLabel := TCastleLabel.Create(FreeAtStop);
  FResultLabel.Color := HexToColor('9B2C2C');
  FResultLabel.Anchor(hpMiddle, 0);
  FResultLabel.Anchor(vpMiddle, 70);
  FResultLabel.Exists := False;
  InsertFront(FResultLabel);
end;

procedure TYamatoBonusView.Stop;
begin
  ClearMountain;
  FreeAndNil(FBeams);
  FreeAndNil(FMountain);
  FreeAndNil(FTurrets);
  inherited;
end;

procedure TYamatoBonusView.BuildGround;
begin
  FGround := TCastleBox.Create(FreeAtStop);
  FGround.Size := Vector3(1600.0, 2.0, 1600.0);
  FGround.Translation := Vector3(0, GroundY - 1.0, 0);
  FGround.Color := HexToColor('7C8363');
  FViewport.Items.Add(FGround);
end;

function TYamatoBonusView.CreateTripleTurret(const Pos: TVector3;
  const AftFacing: Boolean): TYamatoTurret;
var
  Turret: TYamatoTurret;
  Dome, Barrel: TCastleBox;
  I: Integer;
begin
  Turret := TYamatoTurret.Create;
  Turret.Root := TCastleTransform.Create(FreeAtStop);
  Turret.Root.Translation := Pos;
  if AftFacing then
    Turret.Root.Rotation := Vector4(1, 0, 0, DegToRad(6.0))
  else
    Turret.Root.Rotation := Vector4(1, 0, 0, DegToRad(3.0));
  FShipRoot.Add(Turret.Root);

  Dome := TCastleBox.Create(FreeAtStop);
  Dome.Size := Vector3(1.25, 0.55, 1.5);
  Dome.Color := HexToColor('5C6672');
  Turret.Root.Add(Dome);

  Turret.BarrelGroup := TCastleTransform.Create(FreeAtStop);
  Turret.BaseZ := -1.35;
  Turret.BarrelGroup.Translation := Vector3(0, 0.05, Turret.BaseZ);
  Turret.Root.Add(Turret.BarrelGroup);

  for I := -1 to 1 do
  begin
    Barrel := TCastleBox.Create(FreeAtStop);
    Barrel.Size := Vector3(0.14, 0.14, 1.8);
    Barrel.Translation := Vector3(I * 0.34, 0, 0);
    Barrel.Color := HexToColor('3B4252');
    Turret.BarrelGroup.Add(Barrel);
  end;

  Result := Turret;
end;

procedure TYamatoBonusView.BuildYamato;
var
  UpperHull, LowerHull, BowBulb: TCastleBox;
  BridgeBase, BridgeTower, RadarMast, Funnel: TCastleBox;
  MainWing, SideBulge: TCastleBox;
begin
  FShipRoot := TCastleTransform.Create(FreeAtStop);
  FShipRoot.Translation := Vector3(0, GroundY + 26.0, 28.0);
  FViewport.Items.Add(FShipRoot);

  UpperHull := TCastleBox.Create(FreeAtStop);
  UpperHull.Size := Vector3(2.6, 1.1, 14.0);
  UpperHull.Translation := Vector3(0, 0.35, 0);
  UpperHull.Color := HexToColor('4A5568');
  FShipRoot.Add(UpperHull);

  LowerHull := TCastleBox.Create(FreeAtStop);
  LowerHull.Size := Vector3(2.4, 0.95, 13.4);
  LowerHull.Translation := Vector3(0, -0.55, 0.2);
  LowerHull.Color := HexToColor('9E2A2B');
  FShipRoot.Add(LowerHull);

  BowBulb := TCastleBox.Create(FreeAtStop);
  BowBulb.Size := Vector3(1.7, 1.4, 2.8);
  BowBulb.Translation := Vector3(0, -0.1, -7.8);
  BowBulb.Color := HexToColor('8C2323');
  FShipRoot.Add(BowBulb);

  FWaveCore := TCastleBox.Create(FreeAtStop);
  FWaveCore.Size := Vector3(1.05, 1.05, 0.45);
  FWaveCore.Translation := Vector3(0, -0.05, -9.25);
  FWaveCore.Color := HexToColor('F6AD55');
  FShipRoot.Add(FWaveCore);

  { ボーナスステージでは狙いやすいようビーム径をやや絞って精密射撃可能にする }
  FWaveBeam := TCastleBox.Create(FreeAtStop);
  FWaveBeam.Size := Vector3(2.2, 2.2, 420.0);
  FWaveBeam.Translation := Vector3(0, -0.05, -219.0);
  FWaveBeam.Color := Vector4(0.85, 0.96, 1.0, 1.0);
  FWaveBeam.Exists := False;
  FShipRoot.Add(FWaveBeam);

  FWaveBeamOuter := TCastleBox.Create(FreeAtStop);
  FWaveBeamOuter.Size := Vector3(4.2, 4.2, 420.0);
  FWaveBeamOuter.Translation := Vector3(0, -0.05, -219.0);
  FWaveBeamOuter.Color := Vector4(0.25, 0.72, 1.0, 0.45);
  FWaveBeamOuter.Exists := False;
  FShipRoot.Add(FWaveBeamOuter);

  SideBulge := TCastleBox.Create(FreeAtStop);
  SideBulge.Size := Vector3(3.3, 0.7, 9.0);
  SideBulge.Translation := Vector3(0, -0.1, 0.5);
  SideBulge.Color := HexToColor('3D4654');
  FShipRoot.Add(SideBulge);

  MainWing := TCastleBox.Create(FreeAtStop);
  MainWing.Size := Vector3(7.4, 0.22, 3.0);
  MainWing.Translation := Vector3(0, -0.2, 4.2);
  MainWing.Color := HexToColor('9E2A2B');
  FShipRoot.Add(MainWing);

  Funnel := TCastleBox.Create(FreeAtStop);
  Funnel.Size := Vector3(1.1, 1.3, 1.4);
  Funnel.Translation := Vector3(0, 1.3, 0.2);
  Funnel.Color := HexToColor('4A5568');
  FShipRoot.Add(Funnel);

  BridgeBase := TCastleBox.Create(FreeAtStop);
  BridgeBase.Size := Vector3(1.5, 1.1, 2.4);
  BridgeBase.Translation := Vector3(0, 1.3, 2.1);
  BridgeBase.Color := HexToColor('5A6577');
  FShipRoot.Add(BridgeBase);

  BridgeTower := TCastleBox.Create(FreeAtStop);
  BridgeTower.Size := Vector3(1.0, 1.5, 1.4);
  BridgeTower.Translation := Vector3(0, 2.4, 2.2);
  BridgeTower.Color := HexToColor('CBD5E0');
  FShipRoot.Add(BridgeTower);

  RadarMast := TCastleBox.Create(FreeAtStop);
  RadarMast.Size := Vector3(0.25, 1.4, 0.25);
  RadarMast.Translation := Vector3(0, 3.7, 2.2);
  RadarMast.Color := HexToColor('E2E8F0');
  FShipRoot.Add(RadarMast);

  FTurrets.Add(CreateTripleTurret(Vector3(0, 1.15, -5.0), False));
  FTurrets.Add(CreateTripleTurret(Vector3(0, 1.55, -2.7), False));
  FTurrets.Add(CreateTripleTurret(Vector3(0, 1.25,  4.4), True));

  FEngineGlow := TCastleBox.Create(FreeAtStop);
  FEngineGlow.Size := Vector3(1.6, 1.2, 0.6);
  FEngineGlow.Translation := Vector3(0, -0.1, 7.1);
  FEngineGlow.Color := HexToColor('F6AD55');
  FShipRoot.Add(FEngineGlow);

  FMuzzleLight := TCastlePointLight.Create(FreeAtStop);
  FMuzzleLight.Translation := Vector3(0, 2.0, -10.5);
  FMuzzleLight.Color := Vector3(0.5, 0.85, 1.0);
  FMuzzleLight.Intensity := 0.0;
  FShipRoot.Add(FMuzzleLight);
end;

procedure TYamatoBonusView.ClearMountain;
var
  P: TMountainParticle;
begin
  if FMountain = nil then Exit;
  for P in FMountain do
  begin
    if P.Box <> nil then
    begin
      FViewport.Items.Remove(P.Box);
      FreeAndNil(P.Box);
    end;
  end;
  FMountain.Clear;

  if FPoleRoot <> nil then
  begin
    FViewport.Items.Remove(FPoleRoot);
    FreeAndNil(FPoleRoot);
  end;
end;

function TYamatoBonusView.CountPoleSupportParticles: Integer;
var
  P: TMountainParticle;
  HorizDist: Single;
begin
  Result := 0;
  for P in FMountain do
  begin
    { まだ崩れていない（Awake = False）粒のうち、ポール根元の周囲にあるものを数える }
    if (P.Box <> nil) and (not P.Awake) then
    begin
      HorizDist := Sqrt(Sqr(P.Pos.X - FPoleBasePos.X) + Sqr(P.Pos.Z - FPoleBasePos.Z));
      if (HorizDist <= 7.5) and (P.Pos.Y >= FPoleBasePos.Y - 4.0) then
        Inc(Result);
    end;
  end;
end;

procedure TYamatoBonusView.BuildBonusMountainAndPole;
const
  Layers = 12;       // 細かい粒を12段積み上げる
  StepSize = 2.7;    // 粒の間隔を小さく設定
var
  Layer, GridX, GridZ, HalfSpan: Integer;
  DistFromAxis, MaxRadius: Single;
  P: TMountainParticle;
  Jitter, RotAxis: TVector3;
  Shade, MountainTopY: Single;
  PoleShaft, PoleFlag: TCastleBox;
begin
  ClearMountain;
  FScore := 0;
  FDestroyedCount := 0;
  FGameOver := False;
  FAvalancheCheckTimer := 0.0;
  if FResultLabel <> nil then
    FResultLabel.Exists := False;

  { 小粒で崩れやすい円錐状の砂山を生成 }
  for Layer := 0 to Layers - 1 do
  begin
    HalfSpan := Layers - Layer;
    MaxRadius := HalfSpan * StepSize;

    for GridX := -HalfSpan to HalfSpan do
    begin
      for GridZ := -HalfSpan to HalfSpan do
      begin
        DistFromAxis := Sqrt(Sqr(GridX * StepSize) + Sqr(GridZ * StepSize));
        if DistFromAxis > MaxRadius + (Random - 0.5) * 1.6 then
          Continue;

        P := TMountainParticle.Create;
        P.Radius := 1.35 + Random * 0.25; // 小さい粒

        Jitter := Vector3(
          (Random - 0.5) * 0.7,
          (Random - 0.5) * 0.3,
          (Random - 0.5) * 0.7
        );

        P.Pos := Vector3(
          GridX * StepSize + Jitter.X,
          GroundY + P.Radius + Layer * (StepSize * 0.92) + Jitter.Y,
          MountainCenterZ + GridZ * StepSize + Jitter.Z
        );
        P.Vel := TVector3.Zero;
        P.Awake := False;
        P.Scored := False;
        P.LifeTime := 8.0 + Random * 3.0;

        P.Box := TCastleBox.Create(nil);
        P.Box.Size := Vector3(P.Radius * 1.9, P.Radius * 1.9, P.Radius * 1.9);
        P.Box.Translation := P.Pos;

        RotAxis := Vector3(Random - 0.5, Random - 0.5, Random - 0.5);
        if RotAxis.IsZero then
          RotAxis := Vector3(0, 1, 0)
        else
          RotAxis := RotAxis.Normalize;
        P.Box.Rotation := Vector4(RotAxis, Random * Pi);

        { 砂利・小石風の明るいグラデーション }
        Shade := 0.52 + (Layer / Layers) * 0.35 + (Random - 0.5) * 0.08;
        P.Box.Color := Vector4(Shade * 1.08, Shade * 0.96, Shade * 0.78, 1.0);

        FViewport.Items.Add(P.Box);
        FMountain.Add(P);
      end;
    end;
  end;

  FTotalParticles := FMountain.Count;

  { 山頂〜中腹に深く差し込む「棒（ポール）」を設置 }
  MountainTopY := GroundY + Layers * (StepSize * 0.92);
  FPoleBasePos := Vector3(0, MountainTopY - 12.0, MountainCenterZ);
  FPoleVel := TVector3.Zero;
  FPoleTiltAngle := 0.0;
  FPoleTiltAxis := Vector3(1, 0, 0);

  FPoleRoot := TCastleTransform.Create(nil);
  FPoleRoot.Translation := FPoleBasePos;
  FViewport.Items.Add(FPoleRoot);

  { ポール本体（根元を基準点にして上へ26m伸びる） }
  PoleShaft := TCastleBox.Create(FPoleRoot);
  PoleShaft.Size := Vector3(1.1, 26.0, 1.1);
  PoleShaft.Translation := Vector3(0, 13.0, 0);
  PoleShaft.Color := HexToColor('E53E3E'); // 目立つ鮮やかな赤色
  FPoleRoot.Add(PoleShaft);

  { ポール先端のフラッグ（倒れ始めがすぐ分かる目印） }
  PoleFlag := TCastleBox.Create(FPoleRoot);
  PoleFlag.Size := Vector3(5.0, 2.6, 0.3);
  PoleFlag.Translation := Vector3(2.5, 24.5, 0);
  PoleFlag.Color := HexToColor('F6E05E');
  FPoleRoot.Add(PoleFlag);

  { 初期状態でポールを支えている砂利の粒数を記録 }
  FInitialPoleSupport := Max(1, CountPoleSupportParticles);
  FCurrentPoleSupport := FInitialPoleSupport;
end;

procedure TYamatoBonusView.StartSalvo;
begin
  if FGameOver then Exit;
  FSalvoActive := True;
  FSalvoTimer := 0.0;
  FNextTurretIndex := 0;
end;

procedure TYamatoBonusView.FireTurret(const Turret: TYamatoTurret);
var
  I: Integer;
  ForwardDir, RightDir, UpDir: TVector3;
  TurretWorldPos, MuzzlePos: TVector3;
  Beam: TShockBeam;
begin
  ForwardDir := FShipQuat.Rotate(Vector3(0, 0, -1));
  RightDir := FShipQuat.Rotate(Vector3(1, 0, 0));
  UpDir := FShipQuat.Rotate(Vector3(0, 1, 0));

  TurretWorldPos := FShipRoot.Translation + FShipQuat.Rotate(Turret.Root.Translation);

  for I := -1 to 1 do
  begin
    MuzzlePos := TurretWorldPos +
                 RightDir * (I * 0.34) +
                 UpDir * 0.25 +
                 ForwardDir * 2.4;

    Beam := TShockBeam.Create;
    Beam.Transform := TCastleBox.Create(FreeAtStop);
    Beam.Transform.Size := Vector3(0.20, 0.20, 6.5);
    Beam.Transform.Translation := MuzzlePos;
    Beam.Transform.Rotation := FShipRoot.Rotation;
    Beam.Transform.Color := HexToColor('FBD38D');

    Beam.Velocity := FVelocity + ForwardDir * 210.0;
    Beam.LifeTime := 2.4;

    FViewport.Items.Add(Beam.Transform);
    FBeams.Add(Beam);
  end;

  Turret.RecoilOffset := 0.65;
  FMuzzleLight.Color := Vector3(1.0, 0.85, 0.35);
  FFlashIntensity := 180.0;
  FCamShake := Max(FCamShake, 0.30);
end;

procedure TYamatoBonusView.StartWaveGun;
begin
  if FGameOver or (FWaveState <> wgsReady) then
    Exit;
  FWaveState := wgsCharging;
  FWaveTimer := 1.6;
end;

procedure TYamatoBonusView.BlastParticlesAlongRay(const RayStart, RayDir: TVector3;
  const MaxDist, BeamRadius, BlastForce: Single; const SecondsPassed: Single);
var
  P: TMountainParticle;
  ToParticle, ClosestPoint, RadialOut, PushDir: TVector3;
  Proj, DistToAxis: Single;
begin
  if FGameOver then Exit;

  for P in FMountain do
  begin
    if P.Box = nil then Continue;

    ToParticle := P.Pos - RayStart;
    Proj := ToParticle.X * RayDir.X + ToParticle.Y * RayDir.Y + ToParticle.Z * RayDir.Z;

    if (Proj < 0.0) or (Proj > MaxDist) then
      Continue;

    ClosestPoint := RayStart + RayDir * Proj;
    DistToAxis := PointsDistance(P.Pos, ClosestPoint);

    if DistToAxis <= BeamRadius + P.Radius then
    begin
      P.Awake := True;

      if not P.Scored then
      begin
        P.Scored := True;
        Inc(FDestroyedCount);
        Inc(FScore, 100);
      end;

      RadialOut := P.Pos - ClosestPoint;
      if RadialOut.IsZero then
        RadialOut := Vector3(Random - 0.5, 1.0, Random - 0.5)
      else
        RadialOut := RadialOut.Normalize;

      PushDir := (RayDir * 0.65 + RadialOut * 1.2 + Vector3(0, 0.35, 0)).Normalize;
      P.Vel := P.Vel + PushDir * (BlastForce * SecondsPassed);
      P.Box.Color := Vector4(1.0, 0.72, 0.35, 1.0);
    end;
  end;
end;

procedure TYamatoBonusView.TriggerAvalancheSupportCheck;
var
  I, J: Integer;
  P, Other: TMountainParticle;
  HasSupport: Boolean;
  Dx, Dz, Dy: Single;
begin
  { 下の粒が崩れて支えを失った上の粒を連鎖的に崩落（雪崩）させる }
  for I := 0 to FMountain.Count - 1 do
  begin
    P := FMountain[I];
    if (P.Box = nil) or P.Awake then
      Continue;

    { 地面に接している最下段は崩れない }
    if P.Pos.Y <= GroundY + P.Radius * 2.2 then
      Continue;

    HasSupport := False;
    for J := 0 to FMountain.Count - 1 do
    begin
      if I = J then Continue;
      Other := FMountain[J];
      if (Other.Box = nil) or Other.Awake then
        Continue;

      Dy := P.Pos.Y - Other.Pos.Y;
      if (Dy > 0.3) and (Dy <= P.Radius * 2.5) then
      begin
        Dx := Abs(P.Pos.X - Other.Pos.X);
        Dz := Abs(P.Pos.Z - Other.Pos.Z);
        if (Dx <= P.Radius * 2.1) and (Dz <= P.Radius * 2.1) then
        begin
          HasSupport := True;
          Break;
        end;
      end;
    end;

    { 支えがなくなったら滑り落ち始める！ }
    if not HasSupport then
    begin
      P.Awake := True;
      { 滑りやすいよう外側へ初速を与える }
      P.Vel := Vector3(
        (P.Pos.X) * 0.35 + (Random - 0.5) * 2.0,
        -1.5,
        (P.Pos.Z - MountainCenterZ) * 0.35 + (Random - 0.5) * 2.0
      );
      if (not P.Scored) and (not FGameOver) then
      begin
        P.Scored := True;
        Inc(FDestroyedCount);
        Inc(FScore, 100);
      end;
    end;
  end;
end;

procedure TYamatoBonusView.UpdateWaveGun(const SecondsPassed: Single);
var
  ChargeRatio, Pulse: Single;
  MuzzleWorldPos, ForwardDir: TVector3;
begin
  if FGameOver then
  begin
    FWaveBeam.Exists := False;
    FWaveBeamOuter.Exists := False;
    Exit;
  end;

  case FWaveState of
    wgsReady:
      begin
        FWaveCore.Color := HexToColor('F6AD55');
        FWaveCore.Size := Vector3(1.05, 1.05, 0.45);
        FWaveBeam.Exists := False;
        FWaveBeamOuter.Exists := False;
      end;

    wgsCharging:
      begin
        FWaveTimer := FWaveTimer - SecondsPassed;
        ChargeRatio := 1.0 - EnsureRange(FWaveTimer / 1.6, 0.0, 1.0);

        FWaveCore.Color := Vector4(0.3 + ChargeRatio * 0.7, 0.7 + ChargeRatio * 0.3, 1.0, 1.0);
        FWaveCore.Size := Vector3(1.05 + ChargeRatio * 1.1, 1.05 + ChargeRatio * 1.1, 0.45 + ChargeRatio * 0.6);

        FMuzzleLight.Color := Vector3(0.3, 0.8, 1.0);
        FFlashIntensity := 80.0 + ChargeRatio * 240.0;
        FCamShake := Max(FCamShake, ChargeRatio * 0.18);

        if FWaveTimer <= 0 then
        begin
          FWaveState := wgsFiring;
          FWaveTimer := 1.8;
          FWaveBeam.Exists := True;
          FWaveBeamOuter.Exists := True;
        end;
      end;

    wgsFiring:
      begin
        FWaveTimer := FWaveTimer - SecondsPassed;
        Pulse := 1.0 + Sin(FWaveTimer * 45.0) * 0.15;
        FWaveBeam.Size := Vector3(2.2 * Pulse, 2.2 * Pulse, 420.0);
        FWaveBeamOuter.Size := Vector3(4.2 * Pulse, 4.2 * Pulse, 420.0);

        FMuzzleLight.Color := Vector3(0.45, 0.88, 1.0);
        FFlashIntensity := 400.0;
        FCamShake := 0.65;

        ForwardDir := FShipQuat.Rotate(Vector3(0, 0, -1));
        MuzzleWorldPos := FShipRoot.Translation + ForwardDir * 9.0;
        BlastParticlesAlongRay(MuzzleWorldPos, ForwardDir, 420.0, 6.2, 135.0, SecondsPassed);

        if FWaveTimer <= 0 then
        begin
          FWaveBeam.Exists := False;
          FWaveBeamOuter.Exists := False;
          FWaveState := wgsCooldown;
          FWaveTimer := 2.0;
        end;
      end;

    wgsCooldown:
      begin
        FWaveTimer := FWaveTimer - SecondsPassed;
        FWaveCore.Color := HexToColor('718096');
        FWaveCore.Size := Vector3(1.05, 1.05, 0.45);
        if FWaveTimer <= 0 then
          FWaveState := wgsReady;
      end;
  end;
end;

procedure TYamatoBonusView.UpdateMountainAndPolePhysics(const SecondsPassed: Single);
const
  Gravity = 28.0;
var
  I, J: Integer;
  P, Other: TMountainParticle;
  Diff: TVector3;
  Dist, MinDist: Single;
  SupportRatio: Single;
begin
  { 0.12秒ごとに支えを失った粒の連鎖崩落をチェック }
  FAvalancheCheckTimer := FAvalancheCheckTimer - SecondsPassed;
  if FAvalancheCheckTimer <= 0 then
  begin
    TriggerAvalancheSupportCheck;
    FAvalancheCheckTimer := 0.12;
  end;

  for I := FMountain.Count - 1 downto 0 do
  begin
    P := FMountain[I];
    if not P.Awake then
      Continue;

    { 重力落下 }
    P.Vel.Y := P.Vel.Y - Gravity * SecondsPassed;

    { 他の粒との接触反発（粒同士が滑り落ちる挙動） }
    for J := 0 to FMountain.Count - 1 do
    begin
      if I = J then Continue;
      Other := FMountain[J];
      if Other.Box = nil then Continue;

      Diff := P.Pos - Other.Pos;
      MinDist := P.Radius + Other.Radius;
      if (Abs(Diff.X) < MinDist) and (Abs(Diff.Y) < MinDist) and (Abs(Diff.Z) < MinDist) then
      begin
        Dist := Diff.Length;
        if (Dist > 0.001) and (Dist < MinDist) then
        begin
          Diff := Diff / Dist;
          { 摩擦をほぼゼロにして外側へ滑らせる }
          P.Vel := P.Vel + Diff * (32.0 * SecondsPassed);
          P.Pos := P.Pos + Diff * ((MinDist - Dist) * 0.45);
        end;
      end;
    end;

    P.Pos := P.Pos + P.Vel * SecondsPassed;

    { 地面とのバウンド＆高スリップ滑走（摩擦係数を極小に設定） }
    if P.Pos.Y < GroundY + P.Radius then
    begin
      P.Pos.Y := GroundY + P.Radius;
      P.Vel.Y := -P.Vel.Y * 0.28;
      P.Vel.X := P.Vel.X * 0.975; // 非常に滑りやすい
      P.Vel.Z := P.Vel.Z * 0.975;
    end;

    P.Box.Translation := P.Pos;

    P.LifeTime := P.LifeTime - SecondsPassed;
    if P.LifeTime < 1.5 then
    begin
      P.Box.Scale := Vector3(
        Max(0.01, P.LifeTime / 1.5),
        Max(0.01, P.LifeTime / 1.5),
        Max(0.01, P.LifeTime / 1.5)
      );
    end;

    if P.LifeTime <= 0 then
    begin
      FViewport.Items.Remove(P.Box);
      FreeAndNil(P.Box);
      FMountain.Delete(I);
    end;
  end;

  { ポールの支持状態チェック }
  FCurrentPoleSupport := CountPoleSupportParticles;
  SupportRatio := FCurrentPoleSupport / FInitialPoleSupport;

  { ポールを支える砂利が70%未満になったら支えを失い、棒が崩れ動いてゲーム終了！ }
  if (not FGameOver) and (SupportRatio < 0.70) then
  begin
    FGameOver := True;
    FPoleTiltAxis := Vector3(Random - 0.5, 0, Random - 0.5).Normalize;
    FPoleVel := Vector3(FPoleTiltAxis.Z * 5.0, -4.0, -FPoleTiltAxis.X * 5.0);

    FResultLabel.Caption := Format(
      'GAME OVER - 棒が崩れて動きました！'#10 +
      '最終ボーナス得点: %d 点  [Rキーで再挑戦]',
      [FScore]
    );
    FResultLabel.Exists := True;
  end;

  { ゲーム終了後の棒の倒壊アニメーション }
  if FGameOver and (FPoleRoot <> nil) then
  begin
    FPoleTiltAngle := Min(Pi * 0.52, FPoleTiltAngle + SecondsPassed * 1.4);
    FPoleVel.Y := FPoleVel.Y - Gravity * 0.5 * SecondsPassed;
    FPoleBasePos := FPoleBasePos + FPoleVel * SecondsPassed;
    if FPoleBasePos.Y < GroundY + 0.6 then
    begin
      FPoleBasePos.Y := GroundY + 0.6;
      FPoleVel := TVector3.Zero;
    end;
    FPoleRoot.Translation := FPoleBasePos;
    FPoleRoot.Rotation := Vector4(FPoleTiltAxis, FPoleTiltAngle);
  end;
end;

procedure TYamatoBonusView.UpdateWeapons(const SecondsPassed: Single);
const
  TurretFireInterval = 0.09;
var
  Turret: TYamatoTurret;
begin
  if FSalvoActive then
  begin
    FSalvoTimer := FSalvoTimer - SecondsPassed;
    if FSalvoTimer <= 0 then
    begin
      if FNextTurretIndex < FTurrets.Count then
      begin
        FireTurret(FTurrets[FNextTurretIndex]);
        Inc(FNextTurretIndex);
        FSalvoTimer := TurretFireInterval;
      end
      else
        FSalvoActive := False;
    end;
  end;

  for Turret in FTurrets do
  begin
    if Turret.RecoilOffset > 0 then
    begin
      Turret.RecoilOffset := Max(0.0, Turret.RecoilOffset - SecondsPassed * 1.8);
      Turret.BarrelGroup.Translation := Vector3(0, 0.05, Turret.BaseZ + Turret.RecoilOffset);
    end;
  end;

  if FFlashIntensity > 0 then
  begin
    FFlashIntensity := Max(0.0, FFlashIntensity - SecondsPassed * 950.0);
    FMuzzleLight.Intensity := FFlashIntensity;
  end;
end;

procedure TYamatoBonusView.UpdateShipPhysics(const SecondsPassed: Single);
const
  MaxThrustAccel   = 11.0;
  EngineSpoolRate  = 0.45;
  MaxTurnRate      = 0.34;
  AngularSpinUp    = 0.50;
  AngularDamping   = 0.35;
  SpaceDrag        = 0.035;
  MinShipAltitude  = GroundY + 2.5;
var
  InputDir, TargetAngVel: TVector3;
  ResponseRate: Single;
  DeltaQuat: TQuaternion;
  ForwardDir, NextPos, Axis: TVector3;
  Angle: Single;
begin
  if Container.Pressed[keyW] then
    FTargetThrottle := Min(1.0, FTargetThrottle + SecondsPassed * 0.4);
  if Container.Pressed[keyS] then
    FTargetThrottle := Max(0.0, FTargetThrottle - SecondsPassed * 0.4);

  FActualThrottle := FActualThrottle +
    (FTargetThrottle - FActualThrottle) * Min(1.0, SecondsPassed * EngineSpoolRate);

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
    InputDir.Z := 1.1;
  if Container.Pressed[keyE] then
    InputDir.Z := -1.1;

  TargetAngVel := InputDir * MaxTurnRate;
  if not InputDir.IsZero then
    ResponseRate := AngularSpinUp
  else
    ResponseRate := AngularDamping;

  FAngularVel := Lerp(Min(1.0, SecondsPassed * ResponseRate), FAngularVel, TargetAngVel);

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

  ForwardDir := FShipQuat.Rotate(Vector3(0, 0, -1));
  FVelocity := FVelocity + ForwardDir * (FActualThrottle * MaxThrustAccel * SecondsPassed);
  FVelocity := FVelocity * Max(0.0, 1.0 - SpaceDrag * SecondsPassed);

  NextPos := FShipRoot.Translation + FVelocity * SecondsPassed;
  if NextPos.Y < MinShipAltitude then
  begin
    NextPos.Y := MinShipAltitude;
    if FVelocity.Y < 0 then
      FVelocity.Y := 0;
  end;

  FShipRoot.Translation := NextPos;
  FGround.Translation := Vector3(NextPos.X, GroundY - 1.0, NextPos.Z);

  FEngineGlow.Color := Vector4(
    0.8 + FActualThrottle * 0.2,
    0.35 + FActualThrottle * 0.55,
    0.1 + FActualThrottle * 0.5,
    1.0
  );
end;

procedure TYamatoBonusView.UpdateBeams(const SecondsPassed: Single);
var
  I, J: Integer;
  Beam: TShockBeam;
  P: TMountainParticle;
  Hit: Boolean;
begin
  for I := FBeams.Count - 1 downto 0 do
  begin
    Beam := FBeams[I];
    Beam.LifeTime := Beam.LifeTime - SecondsPassed;
    Beam.Transform.Translation := Beam.Transform.Translation + Beam.Velocity * SecondsPassed;

    Hit := Beam.Transform.Translation.Y <= GroundY;

    if not Hit then
    begin
      for J := 0 to FMountain.Count - 1 do
      begin
        P := FMountain[J];
        if (P.Box <> nil) and (PointsDistance(Beam.Transform.Translation, P.Pos) <= P.Radius + 1.0) then
        begin
          BlastParticlesAlongRay(Beam.Transform.Translation - Beam.Velocity.Normalize * 2.0,
            Beam.Velocity.Normalize, 10.0, 3.8, 40.0, 0.25);
          Hit := True;
          Break;
        end;
      end;
    end;

    if Hit or (Beam.LifeTime <= 0) then
    begin
      FViewport.Items.Remove(Beam.Transform);
      Beam.Transform.Free;
      FBeams.Delete(I);
    end;
  end;
end;

procedure TYamatoBonusView.UpdateCamera(const SecondsPassed: Single);
const
  CameraLag = 3.2;
var
  ForwardDir, UpDir, DesiredCamPos, ShakeOffset: TVector3;
  LerpFactor: Single;
begin
  ForwardDir := FShipQuat.Rotate(Vector3(0, 0, -1));
  UpDir := FShipQuat.Rotate(Vector3(0, 1, 0));

  DesiredCamPos := FShipRoot.Translation - ForwardDir * 27.0 + UpDir * 8.5;
  if DesiredCamPos.Y < GroundY + 1.5 then
    DesiredCamPos.Y := GroundY + 1.5;

  LerpFactor := Min(1.0, SecondsPassed * CameraLag);
  FCamPos := Lerp(LerpFactor, FCamPos, DesiredCamPos);
  FCamDir := Lerp(LerpFactor, FCamDir, ForwardDir).Normalize;
  FCamUp := Lerp(LerpFactor, FCamUp, UpDir).Normalize;

  ShakeOffset := TVector3.Zero;
  if FCamShake > 0 then
  begin
    ShakeOffset := Vector3(
      (Random - 0.5) * FCamShake,
      (Random - 0.5) * FCamShake,
      (Random - 0.5) * FCamShake
    );
    FCamShake := Max(0.0, FCamShake - SecondsPassed * 1.8);
  end;

  FViewport.Camera.SetView(FCamPos + ShakeOffset, FCamDir, FCamUp);
end;

procedure TYamatoBonusView.Update(const SecondsPassed: Single; var HandleInput: Boolean);
var
  WaveStatusText: string;
  SupportPct: Single;
begin
  inherited;
  UpdateShipPhysics(SecondsPassed);
  UpdateWeapons(SecondsPassed);
  UpdateWaveGun(SecondsPassed);
  UpdateBeams(SecondsPassed);
  UpdateMountainAndPolePhysics(SecondsPassed);
  UpdateCamera(SecondsPassed);

  case FWaveState of
    wgsReady:    WaveStatusText := '充填完了 [Bキー]';
    wgsCharging: WaveStatusText := Format('充填中... %.1fs', [Max(0.0, FWaveTimer)]);
    wgsFiring:   WaveStatusText := '照射中！！';
    wgsCooldown: WaveStatusText := Format('冷却中... %.1fs', [Max(0.0, FWaveTimer)]);
  end;

  SupportPct := EnsureRange((FCurrentPoleSupport / FInitialPoleSupport) * 100.0, 0.0, 100.0);

  FHudLabel.Caption := Format(
    '[BONUS STAGE: 棒倒し山崩し]  SCORE: %d  |  棒の安定度: %3.0f%% (70%%未満で倒壊)  |  波動砲: %s'#10 +
    'B: 波動砲  |  Space: 三連装主砲  |  R: リセット  |  矢印・Q/E: 操舵  |  W/S: 推力 (X:停止)',
    [
      FScore,
      SupportPct,
      WaveStatusText
    ]
  );
end;

function TYamatoBonusView.Press(const Event: TInputPressRelease): Boolean;
begin
  Result := inherited;
  if Result then Exit;

  if Event.IsKey(keyX) then
  begin
    FTargetThrottle := 0.0;
    Exit(True);
  end;

  if Event.IsKey(keyB) then
  begin
    StartWaveGun;
    Exit(True);
  end;

  if Event.IsKey(keySpace) then
  begin
    if not FSalvoActive then
      StartSalvo;
    Exit(True);
  end;

  if Event.IsKey(keyR) then
  begin
    BuildBonusMountainAndPole;
    Exit(True);
  end;
end;

var
  Window: TCastleWindow;
  BonusView: TYamatoBonusView;
begin
  Randomize;
  Window := TCastleWindow.Create(Application);
  Window.Caption := 'Castle Game Engine - Yamato Bonus Stage (Stick-Pulling)';
  Window.Width := 1280;
  Window.Height := 720;

  BonusView := TYamatoBonusView.Create(Application);
  Window.Container.View := BonusView;

  Window.OpenAndRun;
end.
