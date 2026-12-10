program YamatoWaveGun;

{$APPTYPE GUI}

uses
  SysUtils, Classes, Math, Generics.Collections,
  CastleWindow, CastleViewport, CastleScene, CastleControls,
  CastleCameras, CastleVectors, CastleColors, CastleKeysMouse,
  CastleUIControls, CastleTransform, CastleQuaternions;

type
  { 山を構成する1粒の岩塊パーティクル }
  TMountainParticle = class
    Box: TCastleBox;
    Pos: TVector3;
    Vel: TVector3;
    Radius: Single;
    Awake: Boolean;   // Trueになると重力・吹き飛び演算が有効化
    Scored: Boolean;  // 得点カウント済みフラグ
    LifeTime: Single; // 吹き飛んだ後の消滅タイマー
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

  TYamatoGameView = class(TCastleView)
  private
    const
      GroundY = -80.0;
  private
    FViewport: TCastleViewport;
    FShipRoot: TCastleTransform;
    FEngineGlow: TCastleBox;
    FWaveCore: TCastleBox;      // 艦首波動砲口の発光コア
    FWaveBeam: TCastleBox;      // 極太の波動砲ビーム本体
    FWaveBeamOuter: TCastleBox; // ビーム外周のオーラ
    FMuzzleLight: TCastlePointLight;
    FGround: TCastleBox;

    FTurrets: TObjectList<TYamatoTurret>;
    FMountain: TObjectList<TMountainParticle>;
    FBeams: TObjectList<TShockBeam>;
    FHudLabel: TCastleLabel;

    { 艦体の物理・姿勢 }
    FShipQuat: TQuaternion;
    FVelocity: TVector3;
    FAngularVel: TVector3;
    FTargetThrottle: Single;
    FActualThrottle: Single;

    { スコア・破壊統計 }
    FScore: Integer;
    FTotalParticles: Integer;
    FDestroyedCount: Integer;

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
    procedure BuildParticleMountain;
    procedure ClearMountain;

    procedure StartSalvo;
    procedure FireTurret(const Turret: TYamatoTurret);
    procedure StartWaveGun;

    procedure UpdateShipPhysics(const SecondsPassed: Single);
    procedure UpdateWeapons(const SecondsPassed: Single);
    procedure UpdateWaveGun(const SecondsPassed: Single);
    procedure UpdateMountainPhysics(const SecondsPassed: Single);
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

procedure TYamatoGameView.Start;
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
  FScore := 0;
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

  { 3. 地面・ヤマト・パーティクル山の構築 }
  BuildGround;
  BuildYamato;
  BuildParticleMountain;

  { 4. カメラ初期位置 }
  FCamPos := Vector3(0, GroundY + 44.0, 68.0);
  FCamDir := Vector3(0, 0, -1);
  FCamUp := Vector3(0, 1, 0);

  { 5. HUD }
  FHudLabel := TCastleLabel.Create(FreeAtStop);
  FHudLabel.Color := HexToColor('1B2230');
  FHudLabel.Anchor(hpLeft, 16);
  FHudLabel.Anchor(vpTop, -16);
  InsertFront(FHudLabel);
end;

procedure TYamatoGameView.Stop;
begin
  ClearMountain;
  FreeAndNil(FBeams);
  FreeAndNil(FMountain);
  FreeAndNil(FTurrets);
  inherited;
end;

procedure TYamatoGameView.BuildGround;
begin
  FGround := TCastleBox.Create(FreeAtStop);
  FGround.Size := Vector3(1600.0, 2.0, 1600.0);
  FGround.Translation := Vector3(0, GroundY - 1.0, 0);
  FGround.Color := HexToColor('7C8363');
  FViewport.Items.Add(FGround);
end;

function TYamatoGameView.CreateTripleTurret(const Pos: TVector3;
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

procedure TYamatoGameView.BuildYamato;
var
  UpperHull, LowerHull, BowBulb: TCastleBox;
  BridgeBase, BridgeTower, RadarMast, Funnel: TCastleBox;
  MainWing, SideBulge: TCastleBox;
begin
  FShipRoot := TCastleTransform.Create(FreeAtStop);
  FShipRoot.Translation := Vector3(0, GroundY + 35.0, 40.0); // 山を見渡せる高さに配置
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

  { 艦首波動砲口コア（チャージ中・発射中に青白く輝く） }
  FWaveCore := TCastleBox.Create(FreeAtStop);
  FWaveCore.Size := Vector3(1.05, 1.05, 0.45);
  FWaveCore.Translation := Vector3(0, -0.05, -9.25);
  FWaveCore.Color := HexToColor('F6AD55');
  FShipRoot.Add(FWaveCore);

  { 波動砲ビーム（通常時は非表示 Exists := False） }
  FWaveBeam := TCastleBox.Create(FreeAtStop);
  FWaveBeam.Size := Vector3(3.2, 3.2, 420.0);
  FWaveBeam.Translation := Vector3(0, -0.05, -219.0); // 艦首(-9)から前方420mまで伸びる
  FWaveBeam.Color := Vector4(0.85, 0.96, 1.0, 1.0);
  FWaveBeam.Exists := False;
  FShipRoot.Add(FWaveBeam);

  FWaveBeamOuter := TCastleBox.Create(FreeAtStop);
  FWaveBeamOuter.Size := Vector3(6.2, 6.2, 420.0);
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

procedure TYamatoGameView.ClearMountain;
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
end;

procedure TYamatoGameView.BuildParticleMountain;
const
  Layers = 14;             // 山の高さ段数
  StepSize = 5.6;          // パーティクル間隔
  MountainCenterZ = -55.0; // ヤマト(Z=40)のすぐ目の前に配置
var
  Layer, GridX, GridZ, HalfSpan: Integer;
  DistFromAxis, MaxRadius: Single;
  P: TMountainParticle;
  Jitter, RotAxis: TVector3;
  Shade: Single;
begin
  ClearMountain;
  FDestroyedCount := 0;

  { 円錐状の巨大な岩山をパーティクルの集合体として積み上げる }
  for Layer := 0 to Layers - 1 do
  begin
    HalfSpan := Layers - Layer;
    MaxRadius := HalfSpan * StepSize;

    for GridX := -HalfSpan to HalfSpan do
    begin
      for GridZ := -HalfSpan to HalfSpan do
      begin
        DistFromAxis := Sqrt(Sqr(GridX * StepSize) + Sqr(GridZ * StepSize));
        if DistFromAxis > MaxRadius + (Random - 0.5) * 3.5 then
          Continue;

        P := TMountainParticle.Create;
        P.Radius := 2.9 + Random * 0.7;

        Jitter := Vector3(
          (Random - 0.5) * 1.4,
          (Random - 0.5) * 0.6,
          (Random - 0.5) * 1.4
        );

        P.Pos := Vector3(
          GridX * StepSize + Jitter.X,
          GroundY + P.Radius + Layer * (StepSize * 0.9) + Jitter.Y,
          MountainCenterZ + GridZ * StepSize + Jitter.Z
        );
        P.Vel := TVector3.Zero;
        P.Awake := False;
        P.Scored := False;
        P.LifeTime := 6.0 + Random * 3.0;

        P.Box := TCastleBox.Create(nil);
        P.Box.Size := Vector3(P.Radius * 1.95, P.Radius * 1.95, P.Radius * 1.95);
        P.Box.Translation := P.Pos;

        { 回転軸ベクトルを必ず正規化（長さ1）にする }
        RotAxis := Vector3(Random - 0.5, Random - 0.5, Random - 0.5);
        if RotAxis.IsZero then
          RotAxis := Vector3(0, 1, 0)
        else
          RotAxis := RotAxis.Normalize;
        P.Box.Rotation := Vector4(RotAxis, Random * Pi);

        { 標高に応じた岩肌〜山頂のグラデーション配色 }
        Shade := 0.35 + (Layer / Layers) * 0.45 + (Random - 0.5) * 0.08;
        if Layer >= Layers - 2 then
          P.Box.Color := Vector4(0.92, 0.94, 0.98, 1.0) // 山頂の雪・白岩
        else
          P.Box.Color := Vector4(Shade * 1.05, Shade * 0.95, Shade * 0.82, 1.0);

        FViewport.Items.Add(P.Box);
        FMountain.Add(P);
      end;
    end;
  end;

  FTotalParticles := FMountain.Count;
end;

procedure TYamatoGameView.StartSalvo;
begin
  FSalvoActive := True;
  FSalvoTimer := 0.0;
  FNextTurretIndex := 0;
end;

procedure TYamatoGameView.FireTurret(const Turret: TYamatoTurret);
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
    Beam.Transform.Size := Vector3(0.22, 0.22, 7.0);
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
  FCamShake := Max(FCamShake, 0.32);
end;

procedure TYamatoGameView.StartWaveGun;
begin
  if FWaveState <> wgsReady then
    Exit;
  FWaveState := wgsCharging;
  FWaveTimer := 2.0; // 2.0秒間のエネルギー充填
end;

procedure TYamatoGameView.BlastParticlesAlongRay(const RayStart, RayDir: TVector3;
  const MaxDist, BeamRadius, BlastForce: Single; const SecondsPassed: Single);
var
  P: TMountainParticle;
  ToParticle, ClosestPoint, RadialOut, PushDir: TVector3;
  Proj, DistToAxis: Single;
begin
  for P in FMountain do
  begin
    if P.Box = nil then Continue;

    ToParticle := P.Pos - RayStart;
    Proj := ToParticle.X * RayDir.X + ToParticle.Y * RayDir.Y + ToParticle.Z * RayDir.Z;

    { ビームの射程内にあるか判定 }
    if (Proj < 0.0) or (Proj > MaxDist) then
      Continue;

    ClosestPoint := RayStart + RayDir * Proj;
    DistToAxis := PointsDistance(P.Pos, ClosestPoint);

    { ビーム本体または周囲の衝撃波半径に触れたパーティクルを吹き飛ばす }
    if DistToAxis <= BeamRadius + P.Radius then
    begin
      P.Awake := True;

      if not P.Scored then
      begin
        P.Scored := True;
        Inc(FDestroyedCount);
        Inc(FScore, 50);
      end;

      { ビーム中心から外周へ弾き飛ばすベクトル + 前方への押し出し }
      RadialOut := P.Pos - ClosestPoint;
      if RadialOut.IsZero then
        RadialOut := Vector3(Random - 0.5, 1.0, Random - 0.5)
      else
        RadialOut := RadialOut.Normalize;

      PushDir := (RayDir * 0.75 + RadialOut * 1.15 + Vector3(0, 0.45, 0)).Normalize;
      P.Vel := P.Vel + PushDir * (BlastForce * SecondsPassed);

      { 高熱エネルギーを受けた表現として赤熱色へ変化 }
      P.Box.Color := Vector4(1.0, 0.65, 0.25, 1.0);
    end;
  end;
end;

procedure TYamatoGameView.UpdateWaveGun(const SecondsPassed: Single);
var
  ChargeRatio, Pulse: Single;
  MuzzleWorldPos, ForwardDir: TVector3;
begin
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
        ChargeRatio := 1.0 - EnsureRange(FWaveTimer / 2.0, 0.0, 1.0);

        { 艦首波動砲口に青白いエネルギーが収束する演出 }
        FWaveCore.Color := Vector4(
          0.3 + ChargeRatio * 0.7,
          0.7 + ChargeRatio * 0.3,
          1.0,
          1.0
        );
        FWaveCore.Size := Vector3(
          1.05 + ChargeRatio * 1.1,
          1.05 + ChargeRatio * 1.1,
          0.45 + ChargeRatio * 0.6
        );

        FMuzzleLight.Color := Vector3(0.3, 0.8, 1.0);
        FFlashIntensity := 80.0 + ChargeRatio * 260.0;
        FCamShake := Max(FCamShake, ChargeRatio * 0.22);

        if FWaveTimer <= 0 then
        begin
          FWaveState := wgsFiring;
          FWaveTimer := 2.4; // 2.4秒間照射
          FWaveBeam.Exists := True;
          FWaveBeamOuter.Exists := True;
        end;
      end;

    wgsFiring:
      begin
        FWaveTimer := FWaveTimer - SecondsPassed;

        { ビームの脈動アニメーション }
        Pulse := 1.0 + Sin(FWaveTimer * 45.0) * 0.15;
        FWaveBeam.Size := Vector3(3.4 * Pulse, 3.4 * Pulse, 420.0);
        FWaveBeamOuter.Size := Vector3(6.8 * Pulse, 6.8 * Pulse, 420.0);

        FMuzzleLight.Color := Vector3(0.45, 0.88, 1.0);
        FFlashIntensity := 450.0;
        FCamShake := 0.85; // 激しい発射振動

        { 艦首から前方420mの円柱範囲にある山のパーティクルを粉砕・吹き飛ばす }
        ForwardDir := FShipQuat.Rotate(Vector3(0, 0, -1));
        MuzzleWorldPos := FShipRoot.Translation + ForwardDir * 9.0;
        BlastParticlesAlongRay(MuzzleWorldPos, ForwardDir, 420.0, 11.0, 165.0, SecondsPassed);

        if FWaveTimer <= 0 then
        begin
          FWaveBeam.Exists := False;
          FWaveBeamOuter.Exists := False;
          FWaveState := wgsCooldown;
          FWaveTimer := 2.5;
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

procedure TYamatoGameView.UpdateMountainPhysics(const SecondsPassed: Single);
const
  Gravity = 26.0;
var
  I: Integer;
  P: TMountainParticle;
begin
  for I := FMountain.Count - 1 downto 0 do
  begin
    P := FMountain[I];
    if not P.Awake then
      Continue;

    { 重力落下と移動 }
    P.Vel.Y := P.Vel.Y - Gravity * SecondsPassed;
    P.Pos := P.Pos + P.Vel * SecondsPassed;

    { 地面とのバウンド判定 }
    if P.Pos.Y < GroundY + P.Radius then
    begin
      P.Pos.Y := GroundY + P.Radius;
      P.Vel.Y := -P.Vel.Y * 0.35;
      P.Vel.X := P.Vel.X * 0.82;
      P.Vel.Z := P.Vel.Z * 0.82;
    end;

    P.Box.Translation := P.Pos;

    { 吹き飛んだ岩塊は一定時間後に縮小して消滅 }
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
end;

procedure TYamatoGameView.UpdateWeapons(const SecondsPassed: Single);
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

procedure TYamatoGameView.UpdateShipPhysics(const SecondsPassed: Single);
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

procedure TYamatoGameView.UpdateBeams(const SecondsPassed: Single);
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
        if (P.Box <> nil) and (PointsDistance(Beam.Transform.Translation, P.Pos) <= P.Radius + 1.5) then
        begin
          { 主砲着弾点の周辺パーティクルを吹き飛ばす }
          BlastParticlesAlongRay(Beam.Transform.Translation - Beam.Velocity.Normalize * 4.0,
            Beam.Velocity.Normalize, 16.0, 6.5, 45.0, 0.25);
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

procedure TYamatoGameView.UpdateCamera(const SecondsPassed: Single);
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

procedure TYamatoGameView.Update(const SecondsPassed: Single; var HandleInput: Boolean);
var
  WaveStatusText: string;
  DestroyRatio: Single;
begin
  inherited;
  UpdateShipPhysics(SecondsPassed);
  UpdateWeapons(SecondsPassed);
  UpdateWaveGun(SecondsPassed);
  UpdateBeams(SecondsPassed);
  UpdateMountainPhysics(SecondsPassed);
  UpdateCamera(SecondsPassed);

  case FWaveState of
    wgsReady:    WaveStatusText := '充填完了 [Bキーで発射]';
    wgsCharging: WaveStatusText := Format('エネルギー充填中... %.1fs', [Max(0.0, FWaveTimer)]);
    wgsFiring:   WaveStatusText := '波動砲 照射中！！';
    wgsCooldown: WaveStatusText := Format('冷却中... %.1fs', [Max(0.0, FWaveTimer)]);
  end;

  if FTotalParticles > 0 then
    DestroyRatio := (FDestroyedCount / FTotalParticles) * 100.0
  else
    DestroyRatio := 0.0;

  FHudLabel.Caption := Format(
    'SCORE: %d  |  山岳崩壊率: %5.1f%% (%d / %d)  |  波動砲: %s'#10 +
    'B: 波動砲発射  |  Space: 三連装主砲  |  R: 山を再生成  |  矢印・Q/E: 操舵  |  W/S: 推力 (X:停止)',
    [
      FScore,
      DestroyRatio,
      FDestroyedCount,
      FTotalParticles,
      WaveStatusText
    ]
  );
end;

function TYamatoGameView.Press(const Event: TInputPressRelease): Boolean;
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
    BuildParticleMountain;
    Exit(True);
  end;
end;

var
  Window: TCastleWindow;
  GameView: TYamatoGameView;
begin
  Randomize;
  Window := TCastleWindow.Create(Application);
  Window.Caption := 'Castle Game Engine - Yamato Wave-Motion Gun Game';
  Window.Width := 1280;
  Window.Height := 720;

  GameView := TYamatoGameView.Create(Application);
  Window.Container.View := GameView;

  Window.OpenAndRun;
end.
