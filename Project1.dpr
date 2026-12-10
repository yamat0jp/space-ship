program PhysicsTower;

{$APPTYPE GUI}

uses
  SysUtils, Classes, Generics.Collections,
  CastleWindow, CastleViewport, CastleScene, CastleControls,
  CastleCameras, CastleVectors, CastleColors, CastleKeysMouse,
  CastleUIControls, CastleTransform;

type
  TPhysicsGameView = class(TCastleView)
  private
    FViewport: TCastleViewport;
    FDynamicItems: TObjectList<TCastleTransform>;
    FStatusLabel: TCastleLabel;
    FShotsCount: Integer;
    procedure BuildTower;
    procedure ShootBall;
    procedure UpdateStatus;
  public
    procedure Start; override;
    procedure Stop; override;
    function Press(const Event: TInputPressRelease): Boolean; override;
  end;

procedure TPhysicsGameView.Start;
var
  Ground: TCastleBox;
  GroundBody: TCastleRigidBody;
  GroundCol: TCastleBoxCollider;
  SunLight: TCastleDirectionalLight;
  WalkNav: TCastleWalkNavigation;
begin
  inherited;
  FDynamicItems := TObjectList<TCastleTransform>.Create(False);

  { 1. 3Dビューポート }
  FViewport := TCastleViewport.Create(FreeAtStop);
  FViewport.FullSize := True;
  InsertFront(FViewport);

  { 2. カメラ設定 }
  FViewport.Camera.SetView(
    Vector3(0, 3.5, 11.0),
    Vector3(0, -0.15, -1.0),
    Vector3(0, 1.0, 0)
  );

  { ナビゲーションは Viewport のフロントUIとして追加する }
  WalkNav := TCastleWalkNavigation.Create(FreeAtStop);
  WalkNav.MoveSpeed := 6.0;
  WalkNav.MouseLook := False;
  FViewport.InsertFront(WalkNav);

  { 3. 太陽光 }
  SunLight := TCastleDirectionalLight.Create(FreeAtStop);
  SunLight.Direction := Vector3(-1, -2, -1.5);
  SunLight.Intensity := 1.3;
  FViewport.Items.Add(SunLight);

  { 4. 地面（静的リジッドボディ: Dynamic = False） }
  Ground := TCastleBox.Create(FreeAtStop);
  Ground.Size := Vector3(24.0, 0.5, 24.0);
  Ground.Translation := Vector3(0, -0.25, 0);
  Ground.Color := HexToColor('2E3440');

  GroundBody := TCastleRigidBody.Create(FreeAtStop);
  GroundBody.Dynamic := False;
  Ground.AddBehavior(GroundBody);

  { 摩擦・反発係数は Collider 側に設定する }
  GroundCol := TCastleBoxCollider.Create(FreeAtStop);
  GroundCol.Size := Ground.Size;
  GroundCol.Friction := 0.8;
  GroundCol.Restitution := 0.4;
  Ground.AddBehavior(GroundCol);

  FViewport.Items.Add(Ground);

  { 5. 2D HUD }
  FStatusLabel := TCastleLabel.Create(FreeAtStop);
  FStatusLabel.Color := White;
  FStatusLabel.Anchor(hpLeft, 16);
  FStatusLabel.Anchor(vpTop, -16);
  InsertFront(FStatusLabel);

  { 6. ターゲットのブロックタワーを生成 }
  BuildTower;
end;

procedure TPhysicsGameView.Stop;
begin
  FreeAndNil(FDynamicItems);
  inherited;
end;

procedure TPhysicsGameView.UpdateStatus;
begin
  FStatusLabel.Caption := Format(
    '左クリック / Space: ボール発射 (発射数: %d)  |  R: タワーリセット  |  WASD: 移動',
    [FShotsCount]
  );
end;

procedure TPhysicsGameView.BuildTower;
const
  Cols = 4;
  Rows = 6;
  BlockSize = 1.0;
var
  Item: TCastleTransform;
  Row, Col: Integer;
  Block: TCastleBox;
  Body: TCastleRigidBody;
  ColShape: TCastleBoxCollider;
  StartX, PosX, PosY: Single;
begin
  for Item in FDynamicItems do
  begin
    FViewport.Items.Remove(Item);
    Item.Free;
  end;
  FDynamicItems.Clear;
  FShotsCount := 0;

  StartX := -((Cols - 1) * (BlockSize + 0.05)) * 0.5;

  for Row := 0 to Rows - 1 do
  begin
    for Col := 0 to Cols - 1 do
    begin
      PosX := StartX + Col * (BlockSize + 0.05);
      PosY := (BlockSize * 0.5) + Row * (BlockSize + 0.01);

      Block := TCastleBox.Create(nil);
      Block.Size := Vector3(BlockSize, BlockSize, BlockSize);
      Block.Translation := Vector3(PosX, PosY, 0);
      if Odd(Row + Col) then
        Block.Color := HexToColor('EBCB8B')
      else
        Block.Color := HexToColor('D08770');

      Body := TCastleRigidBody.Create(Block);
      Body.Dynamic := True;
      Block.AddBehavior(Body);

      ColShape := TCastleBoxCollider.Create(Block);
      ColShape.Size := Block.Size;
      ColShape.Mass := 1.0;
      ColShape.Friction := 0.7;
      ColShape.Restitution := 0.2;
      Block.AddBehavior(ColShape);

      FViewport.Items.Add(Block);
      FDynamicItems.Add(Block);
    end;
  end;

  UpdateStatus;
end;

procedure TPhysicsGameView.ShootBall;
var
  Ball: TCastleSphere;
  Body: TCastleRigidBody;
  ColShape: TCastleSphereCollider;
  CamPos, CamDir, CamUp: TVector3;
begin
  FViewport.Camera.GetView(CamPos, CamDir, CamUp);

  Ball := TCastleSphere.Create(nil);
  Ball.Radius := 0.45;
  Ball.Translation := CamPos + CamDir * 1.2;
  Ball.Color := HexToColor('88C0D0');

  Body := TCastleRigidBody.Create(Ball);
  Body.Dynamic := True;
  Body.LinearVelocity := CamDir * 24.0;
  Ball.AddBehavior(Body);

  ColShape := TCastleSphereCollider.Create(Ball);
  ColShape.Radius := Ball.Radius;
  ColShape.Mass := 4.0;
  ColShape.Friction := 0.5;
  ColShape.Restitution := 0.6;
  Ball.AddBehavior(ColShape);

  FViewport.Items.Add(Ball);
  FDynamicItems.Add(Ball);

  Inc(FShotsCount);
  UpdateStatus;
end;

function TPhysicsGameView.Press(const Event: TInputPressRelease): Boolean;
begin
  Result := inherited;
  if Result then Exit;

  if Event.IsKey(keyR) then
  begin
    BuildTower;
    Exit(True);
  end;

  if Event.IsKey(keySpace) or Event.IsMouseButton(buttonLeft) then
  begin
    ShootBall;
    Exit(True);
  end;
end;

var
  Window: TCastleWindow;
  GameView: TPhysicsGameView;
begin
  Window := TCastleWindow.Create(Application);
  Window.Caption := 'Castle Game Engine - 3D Physics Demo';
  Window.Width := 1280;
  Window.Height := 720;

  GameView := TPhysicsGameView.Create(Application);
  Window.Container.View := GameView;

  Window.OpenAndRun;
end.
